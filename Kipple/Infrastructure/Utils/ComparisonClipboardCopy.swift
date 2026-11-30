import AppKit
import Carbon

@MainActor
enum ComparisonClipboardCopy {
    enum Result: Sendable {
        case restored(text: String, stamp: ClipboardReader.Stamp, interrupted: Bool)
        case noSelection
        case unsupportedSelection
        case clipboardUnavailable
        case clipboardBackupUnavailable
        case interrupted
    }

    private enum NativeCopy {
        case copied(ClipboardReader.Snapshot, sourceChanged: Bool)
        case noSelection
        case interrupted
    }

    private static let copyTag: Int64 = 0x4B50_4443 // KPDC
    private static let pollInterval = Duration.milliseconds(10)
    private static let copyTimeout = Duration.milliseconds(750)

    static func capture(
        reader: ClipboardReader, stamp: ClipboardReader.Stamp, input: ClipboardReader.ComparisonInput, target: pid_t
    ) async -> Result {
        let interruption = ComparisonCopyInterruption(copyTag: copyTag)
        defer { interruption.stop() }
        guard await ClipboardReader.comparisonFocusIsCurrent(input, processID: target) else { return .interrupted }
        var sentCopy = false
        return await capture(
            reader: reader, stamp: stamp, input: input,
            isCurrent: { NSWorkspace.shared.frontmostApplication?.processIdentifier == target },
            hasCompetingInteraction: { interruption.didInteract },
            sendCopy: {
                guard !sentCopy || !interruption.didPressKey else { return false }
                sentCopy = true
                return ClipboardCommand.send(CGKeyCode(kVK_ANSI_C), to: target, tag: copyTag)
            }
        )
    }

    static func capture(
        reader: ClipboardReader,
        stamp: ClipboardReader.Stamp,
        input: ClipboardReader.ComparisonInput,
        isCurrent: () -> Bool,
        hasCompetingInteraction: () -> Bool = { false },
        sendCopy: () -> Bool
    ) async -> Result {
        let pasteboard = reader.pasteboard
        guard reader.observation == stamp, isCurrent(), !hasCompetingInteraction(), !Task.isCancelled else {
            return .interrupted
        }
        guard !input.hasEmbeddedObjects else { return .unsupportedSelection }
        guard let backup = PasteboardSnapshot(pasteboard: pasteboard, changeCount: stamp.changeCount) else {
            return reader.observation == stamp ? .clipboardBackupUnavailable : .interrupted
        }
        let result = await readNativeCopy(
            reader: reader, stamp: stamp, isCurrent: isCurrent,
            hasCompetingInteraction: hasCompetingInteraction, sendCopy: sendCopy
        ) { $0.text?.isEmpty == false }
        switch result {
        case let .copied(first, sourceChanged):
            let confirmed: ClipboardReader.Snapshot? = if input.matches(first) {
                first
            } else if !sourceChanged && !first.shouldExcludeFromHistory {
                await confirmNativeCopy(first, input: input, refresh: { nil }, takeCopy: { before in
                    guard let candidate = PasteboardSnapshot(pasteboard: pasteboard, changeCount: before.changeCount),
                          let second = await keepNativeCopy(
                              reader: reader, stamp: before, isCurrent: isCurrent,
                              hasCompetingInteraction: hasCompetingInteraction, sendCopy: sendCopy
                          ) else { return nil }
                    if second.text != first.text, input.matches(second) {
                        // The second copy is ours. Keep the earlier, unconfirmed write available to history.
                        _ = candidate.write(to: pasteboard) { reader.observation == second.stamp }
                        return nil
                    }
                    return second
                })
            } else {
                nil
            }
            guard let confirmed, let text = confirmed.text else { return .interrupted }
            return restore(backup, replacing: confirmed.stamp, text: text, reader: reader) {
                !sourceChanged && isCurrent() && !hasCompetingInteraction()
            }
        case .noSelection: return .noSelection
        case .interrupted: return .interrupted
        }
    }

    static func copyForDesktopNote(
        reader: ClipboardReader, stamp: ClipboardReader.Stamp, in app: NSRunningApplication
    ) async -> ClipboardReader.Snapshot? {
        let target = app.processIdentifier
        let interruption = ComparisonCopyInterruption(copyTag: copyTag)
        defer { interruption.stop() }
        guard let input = await latestSelection(in: app) else { return nil }

        let result = await confirmDesktopNoteCopy(
            at: stamp, input: input,
            refresh: { await ClipboardReader.comparisonInput(in: app, includeListMarkers: false) },
            takeCopy: { before in
                guard await ClipboardReader.comparisonFocusIsCurrent(input, processID: target) else { return nil }
                let confirming = before != stamp
                return await keepNativeCopy(
                    reader: reader, stamp: before,
                    isCurrent: { NSWorkspace.shared.frontmostApplication?.processIdentifier == target },
                    hasCompetingInteraction: { interruption.didInteract || (confirming && interruption.didPressKey) },
                    sendCopy: { ClipboardCommand.send(CGKeyCode(kVK_ANSI_C), to: target, tag: copyTag) }
                )
            }
        )
        guard var result, await ClipboardReader.comparisonFocusIsCurrent(input, processID: target),
              !interruption.didInteract, reader.observation == result.stamp else { return nil }
        result.source = .init(
            name: app.localizedName, bundleID: app.bundleIdentifier, processID: target, windowTitle: input.windowTitle
        )
        return result
    }

    private static func latestSelection(in app: NSRunningApplication) async -> ClipboardReader.ComparisonInput? {
        for _ in 0..<3 {
            guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
            else { return nil }
            if let input = await ClipboardReader.comparisonInput(in: app, includeListMarkers: false) { return input }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return nil
    }

    static func confirmDesktopNoteCopy(
        at stamp: ClipboardReader.Stamp,
        input: ClipboardReader.ComparisonInput,
        refresh: () async -> ClipboardReader.ComparisonInput?,
        takeCopy: (ClipboardReader.Stamp) async -> ClipboardReader.Snapshot?
    ) async -> ClipboardReader.Snapshot? {
        guard let first = await takeCopy(stamp) else { return nil }
        return await confirmNativeCopy(first, input: input, refresh: refresh, takeCopy: takeCopy)
    }

    private static func confirmNativeCopy(
        _ first: ClipboardReader.Snapshot,
        input: ClipboardReader.ComparisonInput,
        refresh: () async -> ClipboardReader.ComparisonInput?,
        takeCopy: (ClipboardReader.Stamp) async -> ClipboardReader.Snapshot?
    ) async -> ClipboardReader.Snapshot? {
        guard let text = first.text, input.acceptsSource(of: first) else { return nil }
        if first.hasSourceDeclaration || input.matchesSelectionText(text) { return first }

        // AX can briefly lag after a selection change. A match here needs only the original copy.
        let current = await refresh() ?? input
        guard current.focus == input.focus, current.acceptsSource(of: first) else { return nil }
        if current.matchesSelectionText(text) { return first }

        // Ask the same focused app to copy again when its native and AX representations differ.
        guard let confirmed = await takeCopy(first.stamp), confirmed.text == text,
              input.acceptsSource(of: confirmed), current.acceptsSource(of: confirmed)
        else { return nil }
        if let firstURL = first.sourceURI, let confirmedURL = confirmed.sourceURI, firstURL != confirmedURL { return nil }
        return confirmed
    }

    static func keepNativeCopy(
        reader: ClipboardReader,
        stamp: ClipboardReader.Stamp,
        isCurrent: () -> Bool,
        hasCompetingInteraction: () -> Bool = { false },
        sendCopy: () -> Bool
    ) async -> ClipboardReader.Snapshot? {
        let result = await readNativeCopy(
            reader: reader, stamp: stamp, isCurrent: isCurrent,
            hasCompetingInteraction: hasCompetingInteraction, sendCopy: sendCopy
        ) { !$0.shouldExcludeFromHistory && $0.text?.isEmpty == false }
        guard case .copied(let snapshot, false) = result, !Task.isCancelled, isCurrent(), !hasCompetingInteraction(),
              reader.observation == snapshot.stamp else { return nil }
        return snapshot
    }

    private static func readNativeCopy(
        reader: ClipboardReader,
        stamp: ClipboardReader.Stamp,
        isCurrent: () -> Bool,
        hasCompetingInteraction: () -> Bool,
        sendCopy: () -> Bool,
        matches: (ClipboardReader.Snapshot) async -> Bool
    ) async -> NativeCopy {
        guard reader.observation == stamp, isCurrent(), !hasCompetingInteraction(), !Task.isCancelled else {
            return .interrupted
        }
        guard sendCopy() else { return .noSelection }

        let deadline = ContinuousClock.now + copyTimeout
        var sourceChanged = false
        while ContinuousClock.now < deadline {
            guard !hasCompetingInteraction(), !Task.isCancelled else { return .interrupted }
            // A dispatched copy can still arrive after the user switches apps.
            sourceChanged = sourceChanged || !isCurrent()
            let incoming = reader.observation
            guard incoming.accessRevision == stamp.accessRevision,
                  incoming.changeCount <= stamp.changeCount + 1 else { return .interrupted }
            if incoming.changeCount != stamp.changeCount, reader.pasteboard.types?.contains(.string) == true {
                guard let copy = reader.read(), copy.stamp == incoming,
                      await matches(copy), !hasCompetingInteraction(), reader.observation == incoming
                else { return .interrupted }
                // Give a second clipboard writer an opportunity to publish its new revision.
                try? await Task.sleep(for: pollInterval)
                return .copied(copy, sourceChanged: sourceChanged)
            }
            try? await Task.sleep(for: pollInterval)
        }
        return !sourceChanged && isCurrent() && reader.observation == stamp ? .noSelection : .interrupted
    }

    static func captureLocalSelection(
        reader: ClipboardReader, stamp: ClipboardReader.Stamp, copy: () -> Bool
    ) -> Result {
        guard !Task.isCancelled, reader.observation == stamp else { return .interrupted }
        guard reader.accessBehavior != .alwaysDeny else { return .clipboardUnavailable }
        let pasteboard = reader.pasteboard
        guard let backup = PasteboardSnapshot(pasteboard: pasteboard, changeCount: stamp.changeCount) else {
            return .clipboardBackupUnavailable
        }
        guard reader.observation == stamp else { return .interrupted }

        let handled = copy()
        let incoming = reader.observation
        guard incoming != stamp else { return .noSelection }
        guard incoming.changeCount == stamp.changeCount + 1,
              incoming.accessRevision == stamp.accessRevision else { return .interrupted }
        let text = pasteboard.string(forType: .string) ?? ""
        return restore(backup, replacing: incoming, text: text, reader: reader) { handled }
    }

    private static func restore(
        _ backup: PasteboardSnapshot,
        replacing copy: ClipboardReader.Stamp,
        text: String,
        reader: ClipboardReader,
        isCurrent: () -> Bool
    ) -> Result {
        guard reader.observation == copy else { return .interrupted }
        // A copy we already attributed still needs cleanup if the user switches focus or cancels.
        let interrupted = !isCurrent() || Task.isCancelled
        let revision = backup.write(to: reader.pasteboard) { reader.observation == copy }
        guard revision >= 0 else {
            return reader.observation == copy ? .clipboardUnavailable : .interrupted
        }
        return .restored(
            text: text, stamp: ClipboardReader.Stamp(changeCount: revision, accessRevision: copy.accessRevision),
            interrupted: interrupted
        )
    }
}

/// Observe only during a selection copy. Regular copy commands still go to their destination normally.
@MainActor
private final class ComparisonCopyInterruption {
    private let copyTag: Int64
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private(set) var didInteract = false
    private(set) var didPressKey = false

    init(copyTag: Int64) {
        self.copyTag = copyTag
        let events: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            self?.observe(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            self?.observe(event)
            return event
        }
    }

    func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    }

    private func observe(_ event: NSEvent) {
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != copyTag else { return }
        if event.type == .keyDown { didPressKey = true }
        if event.type != .keyDown
            || (event.modifierFlags.contains(.command) && [kVK_ANSI_C, kVK_ANSI_X].contains(Int(event.keyCode))) {
            didInteract = true
        }
    }
}
