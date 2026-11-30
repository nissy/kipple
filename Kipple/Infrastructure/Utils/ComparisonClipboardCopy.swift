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
        case notDispatched
        case noClipboardUpdate
        case interrupted
    }

    private static let copyTag: Int64 = 0x4B50_4443 // KPDC
    private static let pollInterval = Duration.milliseconds(10)
    private static let formatSettleInterval = Duration.milliseconds(30)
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
        case .notDispatched, .noClipboardUpdate: return .noSelection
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

        var confirming = false
        let result = await confirmDesktopNoteCopy(
            reader: reader, at: stamp, input: input,
            refresh: { await ClipboardReader.comparisonInput(in: app, forDesktopNote: true) },
            verifyFocus: {
                await ClipboardReader.comparisonFocusIsCurrent(input, processID: target)
                    && !interruption.didInteract && (!confirming || !interruption.didPressKey)
            },
            takeCopy: { before in
                guard await ClipboardReader.comparisonFocusIsCurrent(input, processID: target) else { return nil }
                confirming = before != stamp
                let sendCopy = { ClipboardCommand.send(CGKeyCode(kVK_ANSI_C), to: target, tag: copyTag) }
                return await keepNativeCopy(
                    reader: reader, stamp: before,
                    isCurrent: { NSWorkspace.shared.frontmostApplication?.processIdentifier == target },
                    hasCompetingInteraction: { interruption.didInteract || (confirming && interruption.didPressKey) },
                    readUnchangedClipboard: confirming, sendCopy: sendCopy
                )
            }
        )
        guard var result else { return nil }
        result.source = .init(
            name: app.localizedName, bundleID: app.bundleIdentifier, processID: target, windowTitle: input.windowTitle
        )
        return result
    }

    private static func latestSelection(in app: NSRunningApplication) async -> ClipboardReader.ComparisonInput? {
        for _ in 0..<3 {
            guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
            else { return nil }
            if let input = await ClipboardReader.comparisonInput(in: app, forDesktopNote: true) { return input }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return nil
    }

    static func confirmDesktopNoteCopy(
        reader: ClipboardReader,
        at stamp: ClipboardReader.Stamp,
        input: ClipboardReader.ComparisonInput,
        refresh: () async -> ClipboardReader.ComparisonInput?,
        verifyFocus: () async -> Bool = { true },
        takeCopy: (ClipboardReader.Stamp) async -> ClipboardReader.Snapshot?
    ) async -> ClipboardReader.Snapshot? {
        guard let first = await takeCopy(stamp), !first.hasFileURL else { return nil }
        let confirmed = await confirmNativeCopy(first, input: input, refresh: refresh) { before in
            guard let second = await takeCopy(before), !second.hasFileURL else { return nil }
            return second
        }
        // The asynchronous focus check can overlap a same-revision update to the clipboard.
        guard let confirmed, await verifyFocus(), !Task.isCancelled,
              reader.observation == confirmed.stamp, let latest = reader.read(useCache: false),
              sameSnapshot(confirmed, latest) else { return nil }
        return confirmed
    }

    private static func confirmNativeCopy(
        _ first: ClipboardReader.Snapshot,
        input: ClipboardReader.ComparisonInput,
        refresh: () async -> ClipboardReader.ComparisonInput?,
        takeCopy: (ClipboardReader.Stamp) async -> ClipboardReader.Snapshot?
    ) async -> ClipboardReader.Snapshot? {
        guard let text = first.text, input.acceptsSource(of: first) else { return nil }
        if input.text == text { return first }

        // AX can briefly lag after a selection change. A match here needs only the original copy.
        let current = await refresh() ?? input
        guard current.focus == input.focus, current.acceptsSource(of: first) else { return nil }
        if current.text == text { return first }

        // Ask the same focused app to copy again when its native and AX representations differ.
        guard let confirmed = await takeCopy(first.stamp) else { return nil }
        if confirmed.stamp == first.stamp {
            guard sameSnapshot(first, confirmed) else { return nil }
            return confirmed
        }
        guard confirmed.text == text, confirmed.richText == first.richText, confirmed.htmlByItem == first.htmlByItem,
              confirmed.hasFileURL == first.hasFileURL,
              input.acceptsSource(of: confirmed), current.acceptsSource(of: confirmed)
        else { return nil }
        if let firstURL = first.sourceURI, let confirmedURL = confirmed.sourceURI, firstURL != confirmedURL { return nil }
        return confirmed
    }

    private static func sameSnapshot(_ first: ClipboardReader.Snapshot, _ second: ClipboardReader.Snapshot) -> Bool {
        guard first == second, let text = first.text, let other = second.text else { return false }
        return text.utf8.elementsEqual(other.utf8)
    }

    static func keepNativeCopy(
        reader: ClipboardReader,
        stamp: ClipboardReader.Stamp,
        isCurrent: () -> Bool,
        hasCompetingInteraction: () -> Bool = { false },
        readUnchangedClipboard: Bool = false,
        sendCopy: () -> Bool
    ) async -> ClipboardReader.Snapshot? {
        let result = await readNativeCopy(
            reader: reader, stamp: stamp, isCurrent: isCurrent,
            hasCompetingInteraction: hasCompetingInteraction, sendCopy: sendCopy
        ) { !$0.shouldExcludeFromHistory && $0.text?.isEmpty == false }
        let copy: ClipboardReader.Snapshot?
        switch result {
        case .copied(let snapshot, false):
            copy = snapshot
        case .noClipboardUpdate where readUnchangedClipboard && reader.observation == stamp:
            // An owner can update representations without incrementing the clipboard change count.
            copy = reader.read(useCache: false).flatMap { $0.stamp == stamp ? $0 : nil }
        default:
            return nil
        }
        guard let copy, !Task.isCancelled, isCurrent(), !hasCompetingInteraction(),
              reader.observation == copy.stamp else { return nil }
        return copy
    }

    private static func readNativeCopy(
        reader: ClipboardReader,
        stamp: ClipboardReader.Stamp,
        isCurrent: () -> Bool,
        hasCompetingInteraction: () -> Bool,
        sendCopy: () -> Bool,
        matches: (ClipboardReader.Snapshot) async -> Bool
    ) async -> NativeCopy {
        guard reader.observation == stamp, reader.accessBehavior != .alwaysDeny,
              isCurrent(), !hasCompetingInteraction(), !Task.isCancelled else {
            return .interrupted
        }
        guard sendCopy() else { return .notDispatched }

        let deadline = ContinuousClock.now + copyTimeout
        var sourceChanged = false
        while ContinuousClock.now < deadline {
            guard !hasCompetingInteraction(), !Task.isCancelled else { return .interrupted }
            // A dispatched copy can still arrive after the user switches apps.
            sourceChanged = sourceChanged || !isCurrent()
            let incoming = reader.observation
            guard reader.accessBehavior != .alwaysDeny,
                  incoming.changeCount <= stamp.changeCount + 1 else { return .interrupted }
            if incoming.changeCount != stamp.changeCount, reader.pasteboard.types?.contains(.string) == true {
                // Some apps publish their text before adding formats to the same clipboard revision.
                try? await Task.sleep(for: formatSettleInterval)
                sourceChanged = sourceChanged || !isCurrent()
                guard !Task.isCancelled, !hasCompetingInteraction(),
                      reader.observation.changeCount == incoming.changeCount else { return .interrupted }
                // The first read can resolve the permission prompt without changing the clipboard contents.
                guard let copy = reader.read(useCache: false), copy.stamp.changeCount == incoming.changeCount,
                      await matches(copy), !hasCompetingInteraction(), reader.observation == copy.stamp
                else { return .interrupted }
                // Give a second clipboard writer an opportunity to publish its new revision.
                try? await Task.sleep(for: pollInterval)
                return .copied(copy, sourceChanged: sourceChanged)
            }
            try? await Task.sleep(for: pollInterval)
        }
        guard !sourceChanged, isCurrent(), !hasCompetingInteraction(), !Task.isCancelled,
              reader.observation == stamp else { return .interrupted }
        return .noClipboardUpdate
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
