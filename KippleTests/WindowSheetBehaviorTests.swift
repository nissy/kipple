import AppKit
import XCTest
@testable import Kipple

@MainActor
final class WindowSheetBehaviorTests: XCTestCase {
    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: -2_000, y: -2_000, width: 420, height: 600),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        return window
    }

    func testSheetKeepsParentVisibleAndAutoHideResumesAfterDismissal() async throws {
        let manager = WindowManager()
        let window = makeWindow()
        manager.setMainWindowForTesting(window)
        defer { window.close() }

        for response in [NSApplication.ModalResponse.cancel, .OK] {
            window.orderFront(nil)
            let sheet = makeWindow()
            defer { sheet.close() }

            // SwiftUI can attach its sheet after the parent's resign-key notification.
            let notification = Notification(name: NSWindow.didResignKeyNotification, object: window)
            manager.windowDidResignKey(notification)
            window.beginSheet(sheet, completionHandler: nil)
            XCTAssertTrue(window.attachedSheet === sheet)
            XCTAssertFalse(window.isKeyWindow)

            try await Task.sleep(for: .milliseconds(250))
            XCTAssertTrue(window.isVisible, "Opening details must not hide the history panel")

            window.endSheet(sheet, returnCode: response)
            sheet.orderOut(nil)
            XCTAssertNil(window.attachedSheet)
            XCTAssertTrue(window.isVisible, "Saving or cancelling details must retain the panel")

            manager.windowDidResignKey(notification)
            try await Task.sleep(for: .milliseconds(250))
            XCTAssertFalse(window.isVisible, "Normal auto-hide must resume after the sheet closes")
        }
    }

    func testUnrelatedWindowResigningDoesNotHideMainWindow() async throws {
        let manager = WindowManager()
        let window = makeWindow()
        let otherWindow = makeWindow()
        manager.setMainWindowForTesting(window)
        defer {
            window.close()
            otherWindow.close()
        }
        window.orderFront(nil)

        manager.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: otherWindow))
        try await Task.sleep(for: .milliseconds(250))

        XCTAssertTrue(window.isVisible)
    }

    func testItemEditorOpensAtDefaultSizeAndCenteredOnHistoryDisplay() throws {
        let manager = WindowManager()
        let mainWindow = makeWindow()
        defer { mainWindow.close() }
        let display = try XCTUnwrap(NSScreen.main)
        mainWindow.setFrameOrigin(display.visibleFrame.origin)
        manager.setMainWindowForTesting(mainWindow)

        let item = ClipItem(content: "A history item")
        let window = manager.openItemEditor(item)
        defer { window.close() }
        let visibleFrame = try XCTUnwrap((mainWindow.screen ?? NSScreen.main)?.visibleFrame)
        let initialSize = ClipItemEditorWindow.initialContentSize(for: .item(item.id))
        XCTAssertEqual(window.frame.width, min(initialSize.width, visibleFrame.width), accuracy: 1)
        XCTAssertEqual(window.frame.height, min(initialSize.height, visibleFrame.height), accuracy: 1)
        XCTAssertEqual(window.frame.midX, visibleFrame.midX, accuracy: 1)
        XCTAssertEqual(window.frame.midY, visibleFrame.midY, accuracy: 1)
        XCTAssertTrue(visibleFrame.insetBy(dx: -1, dy: -1).contains(window.frame))
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertTrue(manager.openItemEditor(item) === window)
    }

    func testItemEditorRetainsItsWindowUntilSavingCompletes() throws {
        let manager = WindowManager()
        let item = ClipItem(content: "A history item")
        let window = try XCTUnwrap(manager.openItemEditor(item) as? ClipItemEditorWindow)
        defer { window.close() }

        window.isSaving = true
        XCTAssertFalse(manager.windowShouldClose(window))
        window.isSaving = false
        XCTAssertTrue(manager.windowShouldClose(window))

        window.close()
        let reopened = manager.openItemEditor(item)
        defer { reopened.close() }
        XCTAssertFalse(reopened === window)
    }

    func testAddingHistoryOpensASeparateDraftAndReusesItWhileOpen() throws {
        let manager = WindowManager()
        let draft = try XCTUnwrap(manager.openItemEditor() as? ClipItemEditorWindow)
        let edit = manager.openItemEditor(ClipItem(content: "Existing history"))
        defer { edit.close() }
        XCTAssertEqual(draft.target, .newItem)
        XCTAssertEqual(draft.title, AppSettings.shared.localizedString("Add History Item"))
        XCTAssertTrue(manager.openItemEditor() === draft)
        XCTAssertFalse(edit === draft)

        draft.close()
        let reopened = manager.openItemEditor()
        defer { reopened.close() }
        XCTAssertFalse(reopened === draft)
    }

    func testNewItemEditorShowsTenLinesAtItsDefaultSize() async throws {
        let manager = WindowManager()
        let window = manager.openItemEditor()
        defer { window.close() }
        await Task.yield()
        window.displayIfNeeded()

        let editor = try XCTUnwrap(window.contentView.flatMap(findEditor))
        XCTAssertIdentical(window.firstResponder, editor)
        XCTAssertEqual(editor.enclosingScrollView?.rulersVisible, true)
        XCTAssertTrue(editor.enclosingScrollView?.verticalRulerView is SimpleLineNumberRulerView)
        let viewport = try XCTUnwrap(editor.enclosingScrollView?.contentSize)
        let lineHeight = try XCTUnwrap(editor.defaultParagraphStyle?.minimumLineHeight)
        XCTAssertEqual(viewport.height - editor.textContainerInset.height * 2, lineHeight * 10, accuracy: 1)
    }

    func testMinimumItemEditorKeepsBodyHeightAndLeavesSpaceForActions() async throws {
        let manager = WindowManager()
        let window = manager.openItemEditor()
        defer { window.close() }
        window.setContentSize(window.contentMinSize)
        await Task.yield()
        window.displayIfNeeded()

        let root = try XCTUnwrap(window.contentView)
        let editor = try XCTUnwrap(findEditor(in: root))
        let editorScroll = try XCTUnwrap(editor.enclosingScrollView)
        let formScroll = try XCTUnwrap(editorScroll.superview?.enclosingScrollView)
        let lineHeight = try XCTUnwrap(editor.defaultParagraphStyle?.minimumLineHeight)
        XCTAssertEqual(editorScroll.contentSize.height - editor.textContainerInset.height * 2, lineHeight * 10, accuracy: 1)
        XCTAssertGreaterThan(formScroll.documentView?.bounds.height ?? 0, formScroll.contentSize.height)

        let form = formScroll.convert(formScroll.bounds, to: root)
        let spaceBelow = root.isFlipped ? root.bounds.maxY - form.maxY : form.minY - root.bounds.minY
        XCTAssertGreaterThanOrEqual(spaceBelow, 32)
    }

    func testEscapeKeepsHistoryDraftOpenWhileBodyHasMarkedText() async throws {
        let manager = WindowManager()
        let window = manager.openItemEditor()
        defer { window.close() }
        await Task.yield()
        window.displayIfNeeded()

        let editor = try XCTUnwrap(window.contentView.flatMap(findEditor))
        XCTAssertTrue(window.makeFirstResponder(editor))
        let draft = "編集中の本文"
        editor.string = draft
        editor.didChangeText()
        editor.setMarkedText(
            "へんかん",
            selectedRange: NSRange(location: 4, length: 0),
            replacementRange: NSRange(location: draft.utf16.count, length: 0)
        )
        XCTAssertTrue(editor.hasMarkedText())

        let escape = try escapeEvent(for: window)
        window.sendEvent(escape)

        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(editor.string.hasPrefix(draft))

        editor.unmarkText()
        window.sendEvent(escape)
        XCTAssertFalse(window.isVisible)
    }

    func testEscapeKeepsHistoryDraftOpenWhileTitleHasMarkedText() async throws {
        let manager = WindowManager()
        let window = manager.openItemEditor()
        defer { window.close() }
        await Task.yield()
        window.displayIfNeeded()

        let titleEditor = try focusTitle(in: window)
        titleEditor.setMarkedText(
            "へんかん",
            selectedRange: NSRange(location: 4, length: 0),
            replacementRange: NSRange(location: 0, length: 0)
        )
        XCTAssertTrue(titleEditor.hasMarkedText())

        let escape = try escapeEvent(for: window)
        window.sendEvent(escape)
        XCTAssertTrue(window.isVisible)

        titleEditor.unmarkText()
        window.sendEvent(escape)
        XCTAssertFalse(window.isVisible)
    }

    func testReturnFromTitleFocusesBodyAndSavesBothFields() async throws {
        let repository = try SwiftDataRepository.make(inMemory: true)
        let service = ModernClipboardService(testRepository: repository)
        let adapter = ModernClipboardServiceAdapter(modernService: service, refreshPeriodically: false)
        let manager = WindowManager()
        let window = manager.openItemEditor(nil, adapter: adapter)
        defer { window.close() }
        let titleEditor = try focusTitle(in: window)
        titleEditor.insertText("打ち合わせ", replacementRange: titleEditor.selectedRange())
        let enter = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        window.sendEvent(enter)

        let editor = try XCTUnwrap(window.contentView.flatMap(findEditor))
        let deadline = ContinuousClock.now + .seconds(2)
        while window.firstResponder !== editor && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertIdentical(window.firstResponder, editor)
        editor.insertText("議事録", replacementRange: editor.selectedRange())
        let save = try find(AppSettings.shared.localizedString("Save"), in: window, role: .button)
        XCTAssertEqual(save.accessibilityPerformPress?(), true)
        let saveDeadline = ContinuousClock.now + .seconds(3)
        while window.isVisible && ContinuousClock.now < saveDeadline { try await Task.sleep(for: .milliseconds(20)) }
        let saved = try await repository.loadAll()
        XCTAssertEqual(saved.first?.title, "打ち合わせ")
        XCTAssertEqual(saved.first?.content, "議事録")
    }

    func testCorrectingAnOverlongTitleClearsItsErrorBeforeSavingAgain() async throws {
        let repository = try SwiftDataRepository.make(inMemory: true)
        let service = ModernClipboardService(testRepository: repository)
        let adapter = ModernClipboardServiceAdapter(modernService: service, refreshPeriodically: false)
        let manager = WindowManager()
        let window = manager.openItemEditor(nil, adapter: adapter)
        defer { window.close() }

        let body = try XCTUnwrap(window.contentView.flatMap(findEditor))
        body.insertText("本文", replacementRange: body.selectedRange())
        let title = try focusTitle(in: window)
        title.insertText(String(repeating: "a", count: 121), replacementRange: title.selectedRange())
        let save = AppSettings.shared.localizedString("Save")
        XCTAssertEqual(try find(save, in: window, role: .button).accessibilityPerformPress?(), true)
        let warning = AppSettings.shared.localizedString("Enter a title of up to 120 characters.")
        func visibleMessages() -> [String] {
            descendants(of: window).filter { $0.accessibilityRole?() == .staticText }.compactMap { node in
                let selector = NSSelectorFromString("accessibilityValue")
                return node.responds(to: selector)
                    ? node.perform(selector)?.takeUnretainedValue() as? String : node.accessibilityLabel?()
            }
        }
        func expectWarning(_ visible: Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            while visibleMessages().contains(warning) != visible && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(visibleMessages().contains(warning), visible, "Expected \(warning), found \(visibleMessages())")
        }
        try await expectWarning(true)
        let field = try focusTitle(in: window)
        field.insertText("aaa", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        try await expectWarning(false)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(try find(save, in: window, role: .button).accessibilityPerformPress?(), true)
        let saveDeadline = ContinuousClock.now + .seconds(3)
        while window.isVisible && ContinuousClock.now < saveDeadline { try await Task.sleep(for: .milliseconds(20)) }
        let saved = try await repository.loadAll()
        XCTAssertEqual(saved.first?.title, "aaa")
    }

    private func focusTitle(in window: NSWindow) throws -> NSTextView {
        activateAccessibilityTree()
        _ = try find(AppSettings.shared.localizedString("Title"), in: window, role: .textField)
        func findField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap(findField).first
        }
        let field = try XCTUnwrap(window.contentView.flatMap(findField))
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        XCTAssertTrue(editor.isFieldEditor)
        return editor
    }

    func testHistoryEditorStagesMultipleCategoriesUntilSave() async throws {
        let repository = try SwiftDataRepository.make(inMemory: true)
        let item = ClipItem(content: "https://example.com")
        try await repository.save([item])
        let service = ModernClipboardService(testRepository: repository)
        let adapter = ModernClipboardServiceAdapter(modernService: service, refreshPeriodically: false)
        await service.loadHistoryFromRepository()
        await adapter.refreshHistoryForTesting()
        let manager = WindowManager()
        let window = manager.openItemEditor(item, adapter: adapter)
        defer { window.close() }
        activateAccessibilityTree()
        let picker = try find(AppSettings.shared.localizedString("Edit categories"), in: window, role: .button)
        XCTAssertEqual(picker.accessibilityPerformPress?(), true)
        let deadline = ContinuousClock.now + .seconds(3)
        var checkbox: AnyObject?
        repeat {
            try await Task.sleep(for: .milliseconds(20))
            checkbox = NSApp.windows.filter(\.isVisible).flatMap { descendants(of: $0) }.first {
                $0.accessibilityRole?() == .checkBox && $0.accessibilityLabel?() == "OCR"
            }
        } while checkbox == nil && ContinuousClock.now < deadline
        XCTAssertEqual(try XCTUnwrap(checkbox).accessibilityPerformPress?(), true)
        _ = try find("URL, OCR", in: window, role: .button)
        XCTAssertEqual(adapter.history.first?.categoryIDs, [BuiltInCategory.url])
        let save = try find(AppSettings.shared.localizedString("Save"), in: window, role: .button)
        XCTAssertEqual(save.accessibilityPerformPress?(), true)
        let saveDeadline = ContinuousClock.now + .seconds(3)
        while window.isVisible && ContinuousClock.now < saveDeadline { try await Task.sleep(for: .milliseconds(20)) }
        let saved = try await repository.loadAll()
        XCTAssertEqual(saved.first?.categoryIDs, [BuiltInCategory.url, BuiltInCategory.ocr])
    }

    func testDeletingAnEditorDetailIsStagedUntilSave() async throws {
        let repository = try SwiftDataRepository.make(inMemory: true)
        let item = ClipItem(content: "A memo", sourceApp: "Safari", windowTitle: "Meeting",
                            metadata: ClipMetadata(title: "My memo", sourceURI: "https://example.com/notes"))
        try await repository.save([item])
        let service = ModernClipboardService(testRepository: repository)
        let adapter = ModernClipboardServiceAdapter(modernService: service, refreshPeriodically: false)
        await service.loadHistoryFromRepository()
        await adapter.refreshHistoryForTesting()
        let manager = WindowManager()
        let settings = AppSettings.shared
        let removeLink = String(format: settings.localizedString("Remove %@"), settings.localizedString("Source Link"))
        activateAccessibilityTree()
        for action in ["Cancel", "Save"] {
            let window = manager.openItemEditor(item, adapter: adapter)
            defer { window.close() }
            let details = try find(settings.localizedString("Item metadata"), in: window, role: .disclosureTriangle)
            XCTAssertEqual(details.accessibilityPerformPress?(), true)
            let remove = try find(removeLink, in: window, role: .button)
            XCTAssertEqual(remove.accessibilityPerformPress?(), true)
            _ = try find("Meeting", in: window)
            XCTAssertFalse(descendants(of: window).contains { $0.accessibilityLabel?() == removeLink })
            XCTAssertEqual(adapter.history.first?.metadata?.sourceURI, item.metadata?.sourceURI)
            let button = try find(settings.localizedString(action), in: window, role: .button)
            XCTAssertEqual(button.accessibilityPerformPress?(), true)
            let deadline = ContinuousClock.now + .seconds(3)
            while window.isVisible && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertFalse(window.isVisible)
            let saved = try await repository.loadAll()
            XCTAssertEqual(saved.first?.metadata?.sourceURI, action == "Cancel" ? item.metadata?.sourceURI : nil)
            XCTAssertEqual(saved.first?.sourceApp, item.sourceApp)
        }
    }

    private func escapeEvent(for window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1B}",
            charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        ))
    }

    private func findEditor(in view: NSView) -> LiveEditorTextView? {
        if let editor = view as? LiveEditorTextView { return editor }
        return view.subviews.lazy.compactMap { self.findEditor(in: $0) }.first
    }
}
