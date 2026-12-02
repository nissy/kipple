import AppKit
import SwiftUI
import XCTest
@testable import Kipple

@MainActor
final class SettingsScreenTests: XCTestCase {
    func testFeaturePagesAndRelatedSettingsLinks() throws {
        let settings = AppSettings.shared
        let language = settings.appLanguage
        defer { settings.appLanguage = language }
        settings.appLanguage = .japanese

        let model = SettingsViewModel()
        let host = SettingsHostingController(rootView: SettingsView(viewModel: model))
        let window = NSWindow(contentViewController: host)
        window.isReleasedWhenClosed = false
        window.setContentSize(SettingsLayoutMetrics.preferredSize)
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        activateAccessibilityTree()
        XCTAssertEqual(model.selectedTab, .clipboard)

        let pages: [(SettingsViewModel.Tab, String)] = [
            (.clipboard, "履歴の管理"), (.paste, "履歴からの貼り付け"), (.capture, "画面収録の権限"),
            (.comparison, "作業は午後に開始します。"), (.desktopNotes, "付箋の作成"), (.editor, "編集したテキストを履歴に保存する"),
            (.ai, "接続先"), (.general, "起動"), (.fonts, "履歴・付箋の表示"), (.permission, "クリップボードへのアクセス"),
            (.about, "コピー履歴は、このMacだけに保存されます。")
        ]
        XCTAssertEqual(pages.map(\.0), SettingsViewModel.Tab.allCases)
        for (tab, marker) in pages {
            let category = try find(settings.localizedString(tab.titleKey), in: window, role: .button)
            XCTAssertEqual(category.accessibilityPerformPress?(), true)
            _ = try find(marker, in: window)
            if tab == .about { try verifyAboutFooter(in: window) }
            attachScreen(tab.rawValue, view: host.view)
        }

        for (source, link, target) in [
            (SettingsViewModel.Tab.clipboard, "履歴を選んだときの貼り付けを設定", SettingsViewModel.Tab.paste),
            (.desktopNotes, "付箋の編集中に使う保存・クリアのキー", .editor),
            (.capture, "権限を確認…", .permission),
            (.about, "使用する権限を確認", .permission)
        ] {
            model.selectedTab = source
            let button = try find(link, in: window)
            XCTAssertEqual(button.accessibilityPerformPress?(), true)
            let marker = try XCTUnwrap(pages.first { $0.0 == target }?.1)
            _ = try find(marker, in: window)
            XCTAssertEqual(model.selectedTab, target)
        }
        model.selectedTab = .paste
        let queueHelp = try find("複数の履歴を順番に貼り付けるには", in: window)
        XCTAssertEqual(queueHelp.accessibilityPerformPress?(), true)
        _ = try find(settings.localizedString("settings.paste.queue.help"), in: window)
        settings.appLanguage = .english
        model.selectedTab = .comparison
        _ = try find("Work starts in the afternoon.", in: window)
        _ = try find("Use room B.", in: window)
    }

    func testPanelOpensSettingsAndHasNoSeparateAboutAction() throws {
        let manager = WindowManager()
        let clipboard = MockClipboardService()
        clipboard.currentClipboardContent = "clipboard contents"
        let model = MainViewModel(clipboardService: clipboard)
        let openSettings = { manager.openSettings() }
        let panel = MainView(onOpenSettings: openSettings).environmentObject(model)
        let window = MainGlassWindow(contentViewController: NSHostingController(rootView: panel))
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 420, height: 600))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        activateAccessibilityTree()

        let strings = AppSettings.shared
        _ = try find(strings.localizedString("Quit Kipple"), in: window, role: .button)
        let gear = try find(strings.localizedString("Settings"), in: window, role: .button)
        let oldTitle = strings.localizedString("About")
        XCTAssertFalse(descendants(of: window).contains {
            $0.accessibilityRole?() == .button
                && ($0.accessibilityLabel?() == oldTitle || $0.accessibilityHelp?() == oldTitle)
        })
        XCTAssertEqual(gear.accessibilityPerformPress?(), true)
        let settings = try settingsWindow()
        defer { settings.close() }
        let about = try find(strings.localizedString("About Kipple"), in: settings, role: .button)
        XCTAssertEqual(about.accessibilityPerformPress?(), true)
        _ = try find(strings.localizedString("about.history.storage"), in: settings)
        try verifyEditorShortcutIsScoped(to: window, settings: settings, model: model, clipboard: clipboard)
    }

    func testEditorShortcutIsRecordedAndRestoredOnReopeningSettings() throws {
        let settings = AppSettings.shared
        let language = settings.appLanguage
        let oldKey = settings.editorCopyHotkeyKeyCode
        let oldModifiers = settings.editorCopyHotkeyModifierFlags
        defer {
            settings.appLanguage = language
            settings.editorCopyHotkeyKeyCode = oldKey
            settings.editorCopyHotkeyModifierFlags = oldModifiers
        }
        settings.appLanguage = .english
        settings.editorCopyHotkeyKeyCode = 1
        settings.editorCopyHotkeyModifierFlags = Int(NSEvent.ModifierFlags.command.rawValue)
        let manager = WindowManager()
        manager.openSettings()
        activateAccessibilityTree()
        let window = try settingsWindow()
        defer { window.close() }
        _ = try find("Manage History", in: window)
        manager.openSettings(tab: .editor)
        for (code, text) in [(UInt16(0), "a"), (38, "j")] {
            try record("⌘S", code: code, characters: text, modifiers: [], in: window)
            _ = try find("Include Command, Control, or Option in the shortcut.", in: window)
            XCTAssertEqual(settings.editorCopyHotkeyKeyCode, 1)
        }
        try record("⌘S", code: 37, characters: "l", modifiers: .command, in: window)
        _ = try find("This shortcut is already in use. Your previous shortcut has been kept.", in: window)
        try record("⌘S", code: 38, characters: "j", modifiers: [.control, .option], in: window)
        _ = try find("⌃⌥J", in: window, role: .button)
        XCTAssertEqual(settings.editorCopyHotkeyKeyCode, 38)
        XCTAssertEqual(settings.editorCopyHotkeyModifierFlags, Int(NSEvent.ModifierFlags([.control, .option]).rawValue))
        window.performClose(nil)
        manager.openSettings(tab: .editor)
        let reopened = try settingsWindow()
        defer { reopened.close() }
        XCTAssertFalse(reopened === window)
        _ = try find("⌃⌥J", in: reopened, role: .button)
        manager.openSettings(tab: .about)
        _ = try find(settings.localizedString("about.history.storage"), in: reopened)
        XCTAssertEqual(NSApp.windows.filter {
            $0.isVisible && $0.contentViewController is SettingsHostingController<SettingsView>
        }.count, 1)
    }

    func testPasteFormatChangesAlternateLabelAndPersists() throws {
        let suite = "SettingsScreenTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(40, forKey: PlainTextPasteHotkey.keyCodeDefaultsKey)
        let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        defaults.set(Int(modifiers.rawValue), forKey: PlainTextPasteHotkey.modifierDefaultsKey)
        let manager = PlainTextPasteHotkey(defaults: defaults, permissionCheck: { true }, observeChanges: false)
        manager.onTrigger = {}
        let page = PasteSettingsView(plainTextHotkey: manager) {}
            .environment(\.locale, Locale(identifier: "en"))
            .frame(width: 640, height: 400)
        let window = NSWindow(contentViewController: NSHostingController(rootView: page))
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        activateAccessibilityTree()
        _ = try find("Key to paste as plain text", in: window)
        let plain = try find("Unformatted", in: window, role: .radioButton)
        _ = plain.accessibilityPerformPress?()
        _ = try find("Key to paste with formatting", in: window)
        XCTAssertTrue(defaults.bool(forKey: PlainTextPasteHotkey.swapsFormattingDefaultsKey))
        let restored = PlainTextPasteHotkey(defaults: defaults, permissionCheck: { false }, observeChanges: false)
        XCTAssertTrue(restored.swapsPasteFormatting)
        let formatted = try find("Formatted", in: window, role: .radioButton)
        _ = formatted.accessibilityPerformPress?()
        _ = try find("Key to paste as plain text", in: window)
        XCTAssertFalse(defaults.bool(forKey: PlainTextPasteHotkey.swapsFormattingDefaultsKey))
    }

    func testCaptureRejectsBareKeyAndKeepsPreviousShortcutUntilCleared() throws {
        var granted = true
        let manager = TextCaptureHotkeyManager { granted }
        let previous = manager.currentHotkey
        defer { manager.applyHotKey(keyCode: previous?.keyCode ?? 0, modifiers: previous?.modifiers ?? []) }
        XCTAssertTrue(manager.applyHotKey(keyCode: 17, modifiers: [.control, .shift]))
        let view = ScreenTextCaptureSettingsView(manager: manager) {}
            .environment(\.locale, Locale(identifier: "en"))
            .frame(width: 640, height: 360)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        activateAccessibilityTree()
        try record("⌃⇧T", code: 38, characters: "J", modifiers: .shift, in: window)
        _ = try find("Include Command, Control, or Option in the shortcut.", in: window)
        for (code, characters) in [(UInt16(38), "j"), (0, "a")] {
            try record("⌃⇧T", code: code, characters: characters, modifiers: [], in: window)
            _ = try find("Include Command, Control, or Option in the shortcut.", in: window)
            XCTAssertEqual(manager.currentHotkey?.keyCode, 17)
            XCTAssertEqual(manager.currentHotkey?.modifiers, [.control, .shift])
        }
        try record("⌃⇧T", code: 0, characters: "a", modifiers: [.control, .option], in: window)
        _ = try find("⌃⌥A", in: window, role: .button)
        XCTAssertEqual(manager.currentHotkey?.keyCode, 0)
        XCTAssertEqual(manager.currentHotkey?.modifiers, [.control, .option])
        granted = false
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        _ = try find("Not Granted", in: window)
        let assigned = try find("⌃⌥A", in: window, role: .button)
        XCTAssertEqual(assigned.isAccessibilityEnabled?(), false)
        let clear = try find("Clear", in: window, role: .button)
        XCTAssertEqual(clear.isAccessibilityEnabled?(), true)
        XCTAssertEqual(clear.accessibilityPerformPress?(), true)
        _ = try find("Not assigned", in: window)
        XCTAssertNil(manager.currentHotkey)
    }

    func testHistoryShortcutShowsInitialAndLegacySettings() throws {
        let suite = "SettingsScreenTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let configurations: [(Bool?, String)] = [(nil, "⌃⌥M"), (true, "⌃⌥J"), (false, "Not assigned")]
        for (legacyEnabled, label) in configurations {
            defaults.removePersistentDomain(forName: suite)
            if let legacyEnabled {
                defaults.set(38, forKey: "KippleHotkeyCode")
                defaults.set(Int(NSEvent.ModifierFlags([.control, .option]).rawValue), forKey: "KippleHotkeyModifiers")
                defaults.set(legacyEnabled, forKey: "KippleHotkeyEnabled")
            }
            let manager = SimplifiedHotkeyManager.makeForTesting(defaults: defaults)
            defer { manager.setEnabled(false) }
            let window = historyShortcutWindow(manager)
            defer { window.close() }
            _ = try find(label, in: window, role: .button)
        }
    }

    func testHistoryShortcutKeepsWorkingAssignmentAfterInvalidInput() throws {
        let suite = "SettingsScreenTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = SimplifiedHotkeyManager.makeForTesting(defaults: defaults)
        defer { manager.setEnabled(false) }
        let window = historyShortcutWindow(manager)
        defer { window.close() }

        try record("⌃⌥M", code: 0, characters: "a", modifiers: [.control, .option], in: window)
        _ = try find("⌃⌥A", in: window, role: .button)
        manager.refreshHotkeys()
        try record("⌃⌥A", code: 38, characters: "j", modifiers: [], in: window)
        _ = try find("Include Command, Control, or Option in the shortcut.", in: window)
        try record("⌃⌥A", code: 38, characters: "J", modifiers: .shift, in: window)
        _ = try find("Include Command, Control, or Option in the shortcut.", in: window)
        try record("⌃⌥A", code: 8, characters: "c", modifiers: [.control, .shift], in: window)
        _ = try find("This shortcut is already in use. Your previous shortcut has been kept.", in: window)
        XCTAssertEqual(manager.getHotkey().keyCode, 0)
        XCTAssertEqual(manager.getHotkey().modifiers, [.control, .option])
        XCTAssertTrue(manager.debugIsHotKeyRegistered)
        try record("⌃⌥A", code: 36, characters: "\r", modifiers: [.control, .option], in: window)
        try record("⌃⌥Return", code: 120, characters: "\u{f705}", modifiers: [.control, .option], in: window)
        _ = try find("⌃⌥F2", in: window, role: .button)
        let clear = try find("Clear", in: window, role: .button)
        XCTAssertEqual(clear.accessibilityPerformPress?(), true)
        _ = try find("Not assigned", in: window)
        manager.refreshHotkeys()
        XCTAssertFalse(manager.getEnabled())
    }

    private func historyShortcutWindow(_ manager: SimplifiedHotkeyManager) -> NSWindow {
        let page = OpenKippleShortcutSettings(manager: manager)
            .environment(\.locale, Locale(identifier: "en")).frame(width: 640, height: 240)
        let window = NSWindow(contentViewController: NSHostingController(rootView: page))
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        activateAccessibilityTree()
        return window
    }

    private func verifyEditorShortcutIsScoped(
        to panel: NSWindow, settings: NSWindow, model: MainViewModel, clipboard: MockClipboardService
    ) throws {
        let preferences = AppSettings.shared
        let oldCode = preferences.editorClearHotkeyKeyCode
        let oldFlags = preferences.editorClearHotkeyModifierFlags
        defer {
            preferences.editorClearHotkeyKeyCode = oldCode
            preferences.editorClearHotkeyModifierFlags = oldFlags
        }
        preferences.editorClearHotkeyKeyCode = 37
        preferences.editorClearHotkeyModifierFlags = Int(NSEvent.ModifierFlags.command.rawValue)
        panel.orderOut(nil)
        model.editorText = "editor draft"
        NSApp.sendEvent(try keyEvent(37, "l", .command, in: settings))
        XCTAssertEqual(model.editorText, "editor draft")
        XCTAssertEqual(clipboard.currentClipboardContent, "clipboard contents")
        XCTAssertFalse(clipboard.writeToClipboardOnlyCalled)

        panel.makeKeyAndOrderFront(nil)
        _ = try find(preferences.localizedString("Settings"), in: panel, role: .button)
        XCTAssertTrue(panel.isVisible)
        func field(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap { field(in: $0) }.first
        }
        let search = try XCTUnwrap(field(in: try XCTUnwrap(panel.contentView)))
        search.selectText(nil)
        XCTAssertTrue(panel.firstResponder === search.currentEditor())
        NSApp.sendEvent(try keyEvent(37, "l", .command, in: panel))
        XCTAssertEqual(model.editorText, "editor draft")
        XCTAssertEqual(clipboard.currentClipboardContent, "clipboard contents")
        XCTAssertTrue(panel.makeFirstResponder(nil))
        NSApp.sendEvent(try keyEvent(37, "l", .command, in: panel))
        XCTAssertEqual(model.editorText, "")
        XCTAssertTrue(clipboard.writeToClipboardOnlyCalled)
    }

    private func record(
        _ label: String, code: UInt16, characters: String, modifiers: NSEvent.ModifierFlags, in window: NSWindow
    ) throws {
        let button = try find(label, in: window, role: .button)
        XCTAssertEqual(button.accessibilityPerformPress?(), true)
        _ = try find("Press shortcut…", in: window)
        let recorder = try XCTUnwrap(window.firstResponder as? KeyCaptureView)
        recorder.keyDown(with: try keyEvent(code, characters, modifiers, in: window))
    }

    private func keyEvent(
        _ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags, in window: NSWindow
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ))
    }

    private func verifyAboutFooter(in window: NSWindow) throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let stamp = try XCTUnwrap(info["KippleBuildDate"] as? String)
        let version = try XCTUnwrap(info["CFBundleShortVersionString"] as? String)
        let copyright = try XCTUnwrap(info["NSHumanReadableCopyright"] as? String)
        XCTAssertEqual(copyright, "© \(stamp.prefix(4)) Kipple")
        _ = try find("ビルド日時：\(stamp)", in: window)
        _ = try find("Kipple \(version)  ·  \(copyright)", in: window)
    }

    private func settingsWindow() throws -> NSWindow {
        try XCTUnwrap(NSApp.windows.first {
            $0.isVisible && $0.contentViewController is SettingsHostingController<SettingsView>
        })
    }

    private func attachScreen(_ name: String, view: NSView) {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(bitmap)
        let attachment = XCTAttachment(image: image)
        attachment.name = "settings-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

extension SettingsScreenTests {
    func testFontListSearchesDisplayedNameAndRestoresDefaults() throws {
        let appSettings = AppSettings.shared
        let language = appSettings.appLanguage
        let manager = FontManager.shared
        let history = manager.historySettings
        let editorFonts = manager.editorSettings
        defer {
            appSettings.appLanguage = language
            manager.historySettings = history
            manager.editorSettings = editorFonts
        }
        appSettings.appLanguage = .japanese
        manager.historySettings = .default
        manager.editorSettings = .default
        let model = SettingsViewModel()
        let window = fontSettingsWindow(model, size: SettingsLayoutMetrics.minimumSize)
        defer { window.close() }

        let family = "ヒラギノ角ゴシック"
        let font = try XCTUnwrap(FontManager.availableFontFamilies().first { $0.familyName == "Hiragino Sans" })
        for (tab, initial) in [(SettingsViewModel.Tab.clipboard, "システム"), (.editor, "なし")] {
            model.selectedTab = tab
            let section = try openLinkedFontSection(from: tab, in: window)
            XCTAssertEqual(model.selectedTab, .fonts)
            let selected: () -> String? = {
                tab == .clipboard ? FontManager.loadHistoryFontSettings().primaryFontName
                    : FontManager.loadEditorFontSettings().fallbackFontNames.first
            }
            let search = try openFontList(initial, in: window, section: section)
            let list = try XCTUnwrap(search.window)
            XCTAssertTrue(list.makeFirstResponder(search))
            let editor = try XCTUnwrap(search.currentEditor())
            editor.insertText("Kipple-Nonexistent-Font")
            _ = try find("一致するフォントがありません", in: list)
            editor.selectAll(nil)
            editor.insertText(family)
            let row = try find(family, in: list, role: .button)
            XCTAssertFalse(descendants(of: list).contains { $0.accessibilityLabel?() == initial })
            XCTAssertEqual(row.accessibilityPerformPress?(), true)
            XCTAssertEqual(selected(), font.fontName)
            let other = tab == .clipboard ? FontManager.loadEditorFontSettings() : FontManager.loadHistoryFontSettings()
            XCTAssertEqual(other, .default)

            let reopened = try openFontList(family, in: window, section: section)
            XCTAssertEqual(reopened.stringValue, "")
            let reset = try find(initial, in: try XCTUnwrap(reopened.window), role: .button)
            XCTAssertEqual(reset.accessibilityPerformPress?(), true)
            XCTAssertEqual(selected(), tab == .clipboard ? "System" : nil)
        }
    }

    func testEditingOneFallbackPreservesTheOtherSavedFonts() throws {
        let preferences = AppSettings.shared
        let manager = FontManager.shared
        let language = preferences.appLanguage
        let original = manager.editorSettings
        defer { manager.editorSettings = original; preferences.appLanguage = language }
        preferences.appLanguage = .japanese
        manager.editorSettings = FontSettings(
            primaryFontName: "System", primaryFontSize: 13, fallbackFontNames: ["Menlo-Regular", "Helvetica"]
        )
        let model = SettingsViewModel()
        model.selectedTab = .fonts
        let window = fontSettingsWindow(model, size: SettingsLayoutMetrics.preferredSize)
        defer { window.close() }

        let section = try find("テキストの編集", in: window, role: .group)
        _ = try find("Helvetica", in: window, role: .button, within: section)
        let field = try openFontList("Menlo", in: window, section: section)
        let list = try XCTUnwrap(field.window)
        XCTAssertTrue(list.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        editor.insertText("Monaco")
        let replacement = try find("Monaco", in: list, role: .button)
        XCTAssertEqual(replacement.accessibilityPerformPress?(), true)
        XCTAssertEqual(FontManager.loadEditorFontSettings().fallbackFontNames, ["Monaco", "Helvetica"])

        let reopened = try openFontList("Monaco", in: window, section: section)
        let clear = try find("なし", in: try XCTUnwrap(reopened.window), role: .button)
        XCTAssertEqual(clear.accessibilityPerformPress?(), true)
        XCTAssertEqual(FontManager.loadEditorFontSettings().fallbackFontNames, ["Helvetica"])
    }

    private func fontSettingsWindow(_ model: SettingsViewModel, size: NSSize) -> NSWindow {
        let window = NSWindow(contentViewController: SettingsHostingController(rootView: SettingsView(viewModel: model)))
        window.isReleasedWhenClosed = false
        window.setContentSize(size)
        window.makeKeyAndOrderFront(nil)
        activateAccessibilityTree()
        return window
    }

    private func openLinkedFontSection(from tab: SettingsViewModel.Tab, in window: NSWindow) throws -> AnyObject {
        let link = tab == .clipboard ? "表示用フォントを変更" : "編集用フォントを変更"
        let title = tab == .clipboard ? "履歴・付箋の表示" : "テキストの編集"
        let button = try find(link, in: window)
        XCTAssertEqual(button.accessibilityPerformPress?(), true)
        let section = try find(title, in: window, role: .group)
        let frame = try XCTUnwrap(section.accessibilityFrame?())
        XCTAssertTrue(window.convertToScreen(window.contentLayoutRect).contains(frame))
        return section
    }

    private func openFontList(_ label: String, in window: NSWindow, section: AnyObject) throws -> NSTextField {
        func searchField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.placeholderString == "フォントを検索…" { return field }
            return view.subviews.lazy.compactMap { searchField(in: $0) }.first
        }
        let picker = try find(label, in: window, role: .button, within: section)
        XCTAssertEqual(picker.accessibilityPerformPress?(), true)
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            for candidate in NSApp.windows where candidate.isVisible {
                if let view = candidate.contentView, let field = searchField(in: view) { return field }
            }
        } while ContinuousClock.now < deadline
        throw NSError(domain: "SettingsScreenTests", code: 2, userInfo: [
            NSLocalizedDescriptionKey: "Font search field did not appear"
        ])
    }
}

@MainActor
extension XCTestCase {
    func activateAccessibilityTree() {
        // Ask AppKit for this test host’s windows so SwiftUI vends its accessibility elements.
        DispatchQueue.global().async {
            let app = AXUIElementCreateApplication(getpid())
            var windows: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows)
        }
    }

    func find(_ text: String, in window: NSWindow, role: NSAccessibility.Role? = nil, within root: AnyObject? = nil) throws -> AnyObject {
        let deadline = ContinuousClock.now + .seconds(5)
        var labels: [String] = []
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            window.contentView?.layoutSubtreeIfNeeded()
            let nodes = descendants(of: root ?? window)
            labels = nodes.flatMap { [$0.accessibilityLabel?(), value(of: $0)].compactMap { $0 } }
            if let node = nodes.first(where: {
                (role == nil || $0.accessibilityRole?() == role)
                    && ($0.accessibilityLabel?() == text || (value(of: $0)) == text)
            }) { return node }
        } while ContinuousClock.now < deadline
        throw NSError(domain: "AccessibilityTest", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Missing \(text). Visible controls: \(labels.joined(separator: ", "))"
        ])
    }

    private func value(of node: AnyObject) -> String? {
        let selector = NSSelectorFromString("accessibilityValue")
        guard node.responds(to: selector) else { return nil }
        return node.perform(selector)?.takeUnretainedValue() as? String
    }

    func descendants(of node: AnyObject) -> [AnyObject] {
        [node] + (node.accessibilityChildren?() ?? []).flatMap { descendants(of: $0 as AnyObject) }
    }
}
