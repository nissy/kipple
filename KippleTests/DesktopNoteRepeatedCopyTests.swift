import AppKit
import Combine
import XCTest
@testable import Kipple

@MainActor
final class DesktopNoteRepeatedCopyTests: XCTestCase {
    func testThirdExternalCopyPostsOneNoteForTheExistingHistoryItem() async throws {
        let settings = AppSettings.shared
        let previous = settings.desktopNoteOnRepeatedCopy
        let previousDisplay = settings.desktopNoteDisplayID
        let selected = try XCTUnwrap(DesktopNoteDisplay.connected.last)
        settings.desktopNoteOnRepeatedCopy = true
        settings.desktopNoteDisplayID = selected.id
        defer {
            settings.desktopNoteOnRepeatedCopy = previous
            settings.desktopNoteDisplayID = previousDisplay
        }
        var soundCount = 0
        let playSound: () -> Void = { soundCount += 1 }
        let fixture = try RepeatedCopyFixture(playRepeatedCopySound: playSound)
        defer { fixture.pasteboard.releaseGlobally() }
        let text = "Review the desktop release checklist"

        let first = await fixture.copy(text)
        let original = try XCTUnwrap(first)
        _ = await fixture.copy(text)
        await fixture.service.checkClipboardForTesting()
        await fixture.service.recopyFromHistory(original)
        await fixture.service.checkClipboardForTesting()
        XCTAssertTrue(fixture.requests.isEmpty)
        XCTAssertEqual(soundCount, 0)

        let third = await fixture.copy(text)
        XCTAssertEqual(third?.id, original.id)
        for _ in 0..<50 where !fixture.coordinator.isPosted(original.id) {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(fixture.coordinator.isPosted(original.id))
        XCTAssertEqual(soundCount, 1)
        let window = try XCTUnwrap(fixture.noteWindow(for: original.id))
        defer { window.close() }
        XCTAssertTrue(selected.screen.visibleFrame.contains(window.frame))
        XCTAssertEqual(window.level, .floating)

        let deadline = ContinuousClock.now + .milliseconds(2_400)
        while window.level == .floating, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertLessThan(window.level.rawValue, NSWindow.Level.normal.rawValue)
        for _ in 0..<3 { _ = await fixture.copy(text) }
        for _ in 0..<50 where soundCount < 2 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(fixture.requests, [original.id, original.id])
        XCTAssertIdentical(fixture.noteWindow(for: original.id), window)
        XCTAssertTrue(fixture.coordinator.isPosted(original.id))
        XCTAssertEqual(window.level, .floating)
        XCTAssertEqual(soundCount, 2)
        let history = await fixture.service.getHistory()
        XCTAssertEqual(history.map(\.id), [original.id])
    }

    func testManuallyPostingNoteDoesNotPlayRepeatedCopySound() async throws {
        var soundCount = 0
        let playSound: () -> Void = { soundCount += 1 }
        let fixture = try RepeatedCopyFixture(playRepeatedCopySound: playSound)
        defer { fixture.pasteboard.releaseGlobally() }
        let item = await fixture.copy("Add a note from history")
        let itemID = try XCTUnwrap(item?.id)

        await fixture.coordinator.toggle(itemID, on: nil)
        defer { fixture.noteWindow(for: itemID)?.close() }

        XCTAssertTrue(fixture.coordinator.isPosted(itemID))
        XCTAssertEqual(soundCount, 0)
    }

    func testShortcutPostsChangedSelectionAfterAccessibilityCatchesUp() async throws {
        var soundCount = 0
        let fixture = try RepeatedCopyFixture { soundCount += 1 }
        defer { fixture.pasteboard.releaseGlobally() }
        let first = "Previous selection"
        let second = "New selection"
        let html = Data("<b>New selection</b>".utf8)

        await fixture.postSelection(first, copied: first)
        let firstHistory = await fixture.service.getHistory()
        let firstItem = try XCTUnwrap(firstHistory.first)
        let firstNote = try XCTUnwrap(fixture.noteWindow(for: firstItem.id))
        defer { firstNote.close() }

        await fixture.postSelection(first, copied: second, refreshed: second, html: html)
        let history = await fixture.service.getHistory()
        let secondItem = try XCTUnwrap(history.first)
        let secondNote = try XCTUnwrap(fixture.noteWindow(for: secondItem.id))
        defer { secondNote.close() }
        XCTAssertEqual(history.map(\.content), [second, first])
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), second)
        XCTAssertEqual(secondItem.richText?.items.first?[NSPasteboard.PasteboardType.html.rawValue], html)
        XCTAssertEqual(fixture.nativeCopies, 2)
        XCTAssertEqual(fixture.selectionReads, 1)
        XCTAssertEqual(soundCount, 2)
        XCTAssertEqual(secondNote.level, .floating)

        await fixture.postSelection(first, copied: first)
        let afterReposting = await fixture.service.getHistory()
        XCTAssertEqual(afterReposting.map(\.id), [firstItem.id, secondItem.id])
        XCTAssertIdentical(fixture.noteWindow(for: firstItem.id), firstNote)
        XCTAssertEqual(firstNote.level, .floating)
        XCTAssertEqual(soundCount, 3)
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    func testShortcutKeepsAnUnrelatedCopyWithoutPostingIt() async throws {
        let fixture = try RepeatedCopyFixture()
        defer { fixture.pasteboard.releaseGlobally() }
        let previous = await fixture.copy("Old clipboard")
        let original = try XCTUnwrap(previous)
        await fixture.postSelection("Selected text", copied: "Another app copied this")
        let history = await fixture.service.getHistory()
        XCTAssertEqual(history, [original])
        XCTAssertFalse(fixture.coordinator.isPosted(original.id))
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), "Another app copied this")
    }

    func testShortcutConfirmsChangedNativeTextAndPostsOnlyOneNote() async throws {
        var soundCount = 0
        let fixture = try RepeatedCopyFixture { soundCount += 1 }
        defer { fixture.pasteboard.releaseGlobally() }
        let selected = "First paragraph \u{FFFC} Hidden heading \u{FFFC} Second paragraph"
        let copied = "First paragraph\n\nSecond paragraph"
        let html = Data("<p>First paragraph</p><p>Second paragraph</p>".utf8)
        await fixture.postSelection(selected, copied: copied, confirmation: .writes(copied), html: html)
        let history = await fixture.service.getHistory()
        let item = try XCTUnwrap(history.first)
        let note = try XCTUnwrap(fixture.noteWindow(for: item.id))
        defer { note.close() }
        XCTAssertEqual(history.map(\.content), [copied])
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), copied)
        XCTAssertEqual(item.richText?.items.first?[NSPasteboard.PasteboardType.html.rawValue], html)
        XCTAssertEqual(fixture.nativeCopies, 2)
        XCTAssertEqual(soundCount, 1)
        XCTAssertTrue(fixture.requests.isEmpty)
    }

    func testShortcutDoesNotPostWhenTheSecondCopyDiffers() async throws {
        let fixture = try RepeatedCopyFixture()
        defer { fixture.pasteboard.releaseGlobally() }
        await fixture.postSelection("Selected text", copied: "Another app copied this", confirmation: .writes("Selected text"))
        let history = await fixture.service.getHistory()
        XCTAssertTrue(history.isEmpty)
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), "Selected text")
        XCTAssertEqual(fixture.nativeCopies, 2)
    }

    func testShortcutDoesNotTreatDifferentWhitespaceAsTheSameSelection() async throws {
        let fixture = try RepeatedCopyFixture()
        defer { fixture.pasteboard.releaseGlobally() }
        await fixture.postSelection("Order 1 23", copied: "Order 12 3")
        let history = await fixture.service.getHistory()
        defer { history.first.flatMap { fixture.noteWindow(for: $0.id) }?.close() }
        XCTAssertTrue(history.isEmpty)
        XCTAssertEqual(fixture.pasteboard.string(forType: .string), "Order 12 3")
    }

    func testShortcutRejectsCopiesWithTheSameTextAndDifferentLinkDestinations() async throws {
        let fixture = try RepeatedCopyFixture()
        defer { fixture.pasteboard.releaseGlobally() }
        let first = Data(#"<a href="https://example.com/first">Details</a>"#.utf8)
        let second = Data(#"<a href="https://example.com/second">Details</a>"#.utf8)
        await fixture.postSelection(
            "Accessible selection", copied: "Details", confirmation: .writes("Details", html: second), html: first
        )
        let history = await fixture.service.getHistory()
        defer { history.first.flatMap { fixture.noteWindow(for: $0.id) }?.close() }
        XCTAssertTrue(history.isEmpty)
        XCTAssertEqual(fixture.pasteboard.data(forType: .html), second)
        XCTAssertEqual(fixture.nativeCopies, 2)
    }

    func testShortcutCanConfirmNativeCopiesWithoutReadableSelectionText() async throws {
        let fixture = try RepeatedCopyFixture()
        defer { fixture.pasteboard.releaseGlobally() }
        let copied = "Selection from an editor without accessible text"
        await fixture.postSelection("", copied: copied, confirmation: .writes(copied))

        let history = await fixture.service.getHistory()
        let item = try XCTUnwrap(history.first)
        let note = try XCTUnwrap(fixture.noteWindow(for: item.id))
        defer { note.close() }
        XCTAssertEqual(history.map(\.content), [copied])
        XCTAssertEqual(fixture.nativeCopies, 2)
    }

    func testShortcutWithDeniedClipboardAccessDoesNotDispatchCopy() async {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("Original", forType: .string))
        let reader = ClipboardReader(pasteboard: pasteboard) { .alwaysDeny }

        let copy = await ComparisonClipboardCopy.keepNativeCopy(
            reader: reader, stamp: reader.observation, isCurrent: { true },
            sendCopy: {
                XCTFail("Copy must not be sent when clipboard access is denied")
                pasteboard.clearContents()
                return pasteboard.setString("Selection", forType: .string)
            }
        )

        XCTAssertNil(copy)
        XCTAssertEqual(pasteboard.string(forType: .string), "Original")
    }

    func testShortcutHonorsTheClipboardPermissionDecisionDuringCopyRead() async {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let selected = "Selection"

        for decision: NSPasteboard.AccessBehavior in [.alwaysAllow, .alwaysDeny] {
            var access: NSPasteboard.AccessBehavior = .ask
            let reader = ClipboardReader(pasteboard: pasteboard, readAccess: { access }, readText: {
                access = decision
                return pasteboard.string(forType: .string)
            })
            let copy = await ComparisonClipboardCopy.keepNativeCopy(
                reader: reader, stamp: reader.observation, isCurrent: { true },
                sendCopy: {
                    pasteboard.clearContents()
                    return pasteboard.setString(selected, forType: .string)
                }
            )

            XCTAssertEqual(copy?.text, decision == .alwaysAllow ? selected : nil)
            if let copy { XCTAssertEqual(copy.stamp, reader.observation) }
        }
    }

    func testShortcutRejectsFileCopiesEvenWhenTheirPlainTextMatches() async {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let reader = ClipboardReader(pasteboard: pasteboard) { .alwaysAllow }
        let file = "file:///tmp/fixture.txt"

        for fileCopyAt in [1, 2] {
            var copies = 0
            let input = ClipboardReader.ComparisonInput(
                text: fileCopyAt == 1 ? file : "", bundleID: nil, webPageURL: nil, windowBounds: nil
            )
            let copy = await ComparisonClipboardCopy.confirmDesktopNoteCopy(
                reader: reader, at: reader.observation, input: input, refresh: { nil },
                takeCopy: { before in
                    await ComparisonClipboardCopy.keepNativeCopy(
                        reader: reader, stamp: before, isCurrent: { true },
                        sendCopy: {
                            copies += 1
                            let item = NSPasteboardItem()
                            item.setString(file, forType: .string)
                            if copies == fileCopyAt { item.setString(file, forType: .fileURL) }
                            pasteboard.clearContents()
                            return pasteboard.writeObjects([item])
                        }
                    )
                }
            )
            XCTAssertNil(copy)
            XCTAssertEqual(copies, fileCopyAt)
            XCTAssertEqual(pasteboard.string(forType: .fileURL), file)
        }
    }

    func testShortcutKeepsTheNativeUnicodeRepresentation() async throws {
        let fixture = try RepeatedCopyFixture()
        defer { fixture.pasteboard.releaseGlobally() }
        let accessibleText = "Cafe\u{301}"
        let copiedText = "Caf\u{E9}"
        XCTAssertFalse(accessibleText.utf8.elementsEqual(copiedText.utf8))

        await fixture.postSelection(accessibleText, copied: copiedText)
        let history = await fixture.service.getHistory()
        let item = try XCTUnwrap(history.first)
        let note = try XCTUnwrap(fixture.noteWindow(for: item.id))
        defer { note.close() }
        XCTAssertEqual(Array(item.content.utf8), Array(copiedText.utf8))
        let clipboardText = try XCTUnwrap(fixture.pasteboard.string(forType: .string))
        XCTAssertEqual(Array(clipboardText.utf8), Array(copiedText.utf8))
    }

    func testRepeatedCopiesStartOverAfterATimeoutOrDifferentText() async throws {
        let settings = AppSettings.shared
        let previous = settings.desktopNoteOnRepeatedCopy
        settings.desktopNoteOnRepeatedCopy = true
        defer { settings.desktopNoteOnRepeatedCopy = previous }
        let fixture = try RepeatedCopyFixture()
        defer { fixture.pasteboard.releaseGlobally() }
        let text = "Follow up on the action item"

        _ = await fixture.copy(text)
        _ = await fixture.copy(text)
        try await Task.sleep(for: .milliseconds(5_100))
        _ = await fixture.copy(text)
        XCTAssertTrue(fixture.requests.isEmpty)
        _ = await fixture.copy("Another action item")
        _ = await fixture.copy(text)
        _ = await fixture.copy(text)
        XCTAssertTrue(fixture.requests.isEmpty)
        let third = await fixture.copy(text)
        let itemID = try XCTUnwrap(third?.id)
        for _ in 0..<50 where !fixture.coordinator.isPosted(itemID) {
            try await Task.sleep(for: .milliseconds(10))
        }
        defer { fixture.noteWindow(for: itemID)?.close() }
        XCTAssertEqual(fixture.requests, [itemID])
        XCTAssertTrue(fixture.coordinator.isPosted(itemID))
    }

    func testRepeatedCopySettingCanBeTurnedOffAndBackOn() async throws {
        let settings = AppSettings.shared
        let previous = settings.desktopNoteOnRepeatedCopy
        settings.desktopNoteOnRepeatedCopy = false
        defer { settings.desktopNoteOnRepeatedCopy = previous }
        let fixture = try RepeatedCopyFixture()
        defer { fixture.pasteboard.releaseGlobally() }
        let text = "Schedule a follow-up"

        for _ in 0..<3 { _ = await fixture.copy(text) }
        XCTAssertTrue(fixture.requests.isEmpty)

        settings.desktopNoteOnRepeatedCopy = true
        _ = await fixture.copy(text)
        _ = await fixture.copy(text)
        settings.desktopNoteOnRepeatedCopy = false
        settings.desktopNoteOnRepeatedCopy = true
        _ = await fixture.copy(text)
        _ = await fixture.copy(text)
        XCTAssertTrue(fixture.requests.isEmpty)

        let third = await fixture.copy(text)
        let itemID = try XCTUnwrap(third?.id)
        for _ in 0..<50 where !fixture.coordinator.isPosted(itemID) {
            try await Task.sleep(for: .milliseconds(10))
        }
        defer { fixture.noteWindow(for: itemID)?.close() }
        XCTAssertEqual(fixture.requests, [itemID])
        XCTAssertTrue(fixture.coordinator.isPosted(itemID))
    }

    @MainActor
    private final class RepeatedCopyFixture {
        enum Confirmation {
            case notDispatched
            case noWrite
            case writes(String, html: Data? = nil)
            case updates(NSPasteboard.PasteboardType, Data)
        }

        let pasteboard = NSPasteboard.withUniqueName()
        let service: ModernClipboardService
        let coordinator: DesktopNoteWindowCoordinator
        private(set) var requests: [UUID] = []
        private(set) var nativeCopies = 0
        private(set) var selectionReads = 0
        private var observation: AnyCancellable?

        init(playRepeatedCopySound: @escaping () -> Void = {}) throws {
            let pasteboard = self.pasteboard
            service = ModernClipboardService(
                testRepository: try SwiftDataRepository.make(inMemory: true),
                clipboardWriter: { item in
                    pasteboard.clearContents()
                    return pasteboard.setString(item.content, forType: .string) ? pasteboard.changeCount : -1
                },
                clipboardReader: ClipboardReader(
                    pasteboard: pasteboard, readAccess: { .alwaysAllow }, readSelection: { _, _ in nil }
                )
            )
            let adapter = ModernClipboardServiceAdapter(modernService: service, refreshPeriodically: false)
            coordinator = DesktopNoteWindowCoordinator(adapter: adapter, playRepeatedCopySound: playRepeatedCopySound)
            observation = adapter.repeatedCopyDesktopNoteRequests.sink { [weak self] in self?.requests.append($0) }
        }

        func copy(_ content: String) async -> ClipItem? {
            pasteboard.clearContents()
            XCTAssertTrue(pasteboard.setString(content, forType: .string))
            await service.checkClipboardForTesting()
            return await service.getHistory().first
        }

        func postSelection(
            _ selected: String,
            copied: String,
            refreshed: String? = nil,
            confirmation: Confirmation = .notDispatched,
            html: Data? = nil
        ) async {
            let input = ClipboardReader.ComparisonInput(text: selected, bundleID: nil, webPageURL: nil, windowBounds: nil)
            await coordinator.postCopiedSelection { reader, stamp in
                await ComparisonClipboardCopy.confirmDesktopNoteCopy(
                    reader: reader, at: stamp, input: input,
                    refresh: {
                        self.selectionReads += 1
                        return ClipboardReader.ComparisonInput(
                            text: refreshed ?? selected, bundleID: nil, webPageURL: nil, windowBounds: nil
                        )
                    },
                    takeCopy: { before in
                        let isConfirmation = before != stamp
                        let sendCopy: () -> Bool = {
                            self.nativeCopies += 1
                            guard isConfirmation else { return self.write(copied, html: html) }
                            switch confirmation {
                            case .notDispatched: return false
                            case .noWrite: return true
                            case let .writes(text, format): return self.write(text, html: format ?? html)
                            case let .updates(type, data): return self.pasteboard.setData(data, forType: type)
                            }
                        }
                        return await ComparisonClipboardCopy.keepNativeCopy(
                            reader: reader, stamp: before, isCurrent: { true },
                            readUnchangedClipboard: isConfirmation, sendCopy: sendCopy
                        )
                    }
                )
            }
        }

        private func write(_ text: String, html: Data?) -> Bool {
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            if let html { item.setData(html, forType: .html) }
            pasteboard.clearContents()
            return pasteboard.writeObjects([item])
        }

        func noteWindow(for itemID: UUID) -> DesktopNotePanel? {
            NSApp.windows.compactMap { $0 as? DesktopNotePanel }.first {
                ($0.contentViewController as? DesktopNoteContentController)?.hostingController.rootView.item.id == itemID
            }
        }
    }
}

extension DesktopNoteRepeatedCopyTests {
    func testShortcutReadsFormattingPublishedJustAfterTheText() async {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let reader = ClipboardReader(pasteboard: pasteboard) { .alwaysAllow }
        let html = Data("<b>Selected</b>".utf8)

        let copy = await ComparisonClipboardCopy.keepNativeCopy(
            reader: reader, stamp: reader.observation, isCurrent: { true },
            sendCopy: {
                pasteboard.clearContents()
                let written = pasteboard.setString("Selected", forType: .string)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(15))
                    pasteboard.setData(html, forType: .html)
                }
                return written
            }
        )

        XCTAssertEqual(pasteboard.data(forType: .html), html)
        XCTAssertEqual(copy?.richText?.items.first?[NSPasteboard.PasteboardType.html.rawValue], html)
    }

    func testShortcutUsesTheUnchangedFirstCopyWhenConfirmationDoesNotWrite() async throws {
        var soundCount = 0
        let fixture = try RepeatedCopyFixture { soundCount += 1 }
        defer { fixture.pasteboard.releaseGlobally() }
        let text = "Copied only once"
        let html = Data("<b>Copied only once</b>".utf8)
        let before = fixture.pasteboard.changeCount
        await fixture.postSelection("", copied: text, confirmation: .noWrite, html: html)

        let history = await fixture.service.getHistory()
        let item = try XCTUnwrap(history.first)
        let note = try XCTUnwrap(fixture.noteWindow(for: item.id))
        defer { note.close() }
        XCTAssertEqual(history.map(\.content), [text])
        XCTAssertEqual(item.richText?.items.first?[NSPasteboard.PasteboardType.html.rawValue], html)
        XCTAssertEqual(fixture.pasteboard.changeCount, before + 1)
        XCTAssertEqual(fixture.nativeCopies, 2)
        XCTAssertEqual(soundCount, 1)
    }

    func testShortcutRejectsContentModifiedWithoutAClipboardRevision() async throws {
        let fixture = try RepeatedCopyFixture()
        defer { fixture.pasteboard.releaseGlobally() }

        let edits: [(NSPasteboard.PasteboardType, Data)] = [
            (.string, Data("Replacement text".utf8)),
            (.html, Data("<a href='https://example.com/other'>Copied text</a>".utf8))
        ]
        for (type, data) in edits {
            let before = fixture.pasteboard.changeCount
            await fixture.postSelection("Accessible selection", copied: "Copied text", confirmation: .updates(type, data))
            let history = await fixture.service.getHistory()
            defer { history.first.flatMap { fixture.noteWindow(for: $0.id) }?.close() }
            XCTAssertTrue(history.isEmpty)
            XCTAssertEqual(fixture.pasteboard.changeCount, before + 1)
            XCTAssertEqual(fixture.pasteboard.data(forType: type), data)
        }
    }

    func testShortcutRejectsClipboardEditsDuringTheFinalFocusCheck() async {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let reader = ClipboardReader(pasteboard: pasteboard) { .alwaysAllow }
        let input = ClipboardReader.ComparisonInput(text: "", bundleID: nil, webPageURL: nil, windowBounds: nil)
        let edits: [(NSPasteboard.PasteboardType, Data)] = [
            (.string, Data("Replacement text".utf8)),
            (.html, Data("<i>Copied text</i>".utf8))
        ]
        for (type, data) in edits {
            let start = reader.observation
            let copy = await ComparisonClipboardCopy.confirmDesktopNoteCopy(
                reader: reader, at: start, input: input, refresh: { nil },
                verifyFocus: {
                    XCTAssertTrue(pasteboard.setData(data, forType: type))
                    return true
                },
                takeCopy: { before in
                    let confirming = before != start
                    let sendCopy = {
                        guard !confirming else { return true }
                        pasteboard.clearContents()
                        return pasteboard.setString("Copied text", forType: .string)
                    }
                    return await ComparisonClipboardCopy.keepNativeCopy(
                        reader: reader, stamp: before, isCurrent: { true },
                        readUnchangedClipboard: confirming, sendCopy: sendCopy
                    )
                }
            )
            XCTAssertNil(copy)
            XCTAssertEqual(pasteboard.changeCount, start.changeCount + 1)
            XCTAssertEqual(pasteboard.data(forType: type), data)
        }
    }
}
