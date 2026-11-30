import AppKit
import SwiftUI

struct TextComparisonSettingsView: View {
    var body: some View {
        SettingsGroup("Compare Text") {
            ClipboardActionHotkeyRow(
                hotkey: .comparison,
                label: "Global Hotkey",
                description: "Compare the clipboard text with text selected in the frontmost app.",
                unavailableMessage: "The comparison shortcut is unavailable. Choose a different shortcut."
            )
        }
    }
}

struct ClipboardActionHotkeyRow: View {
    @ObservedObject var hotkey: ClipboardActionHotkey
    let label: LocalizedStringKey
    let description: LocalizedStringKey
    let unavailableMessage: LocalizedStringKey
    @State private var keyCode: UInt16 = 0
    @State private var modifiers: NSEvent.ModifierFlags = []
    @State private var error: ClipboardActionHotkey.ConfigurationError?

    var body: some View {
        Group {
            SettingsRow(label: label, description: description) {
                HotkeyRecorderField(keyCode: $keyCode, modifierFlags: $modifiers) { keyCode, modifiers in
                    error = hotkey.apply(keyCode: keyCode, modifiers: modifiers)
                    loadShortcut()
                }
            }
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .onAppear(perform: loadShortcut)
    }

    private var message: LocalizedStringKey? {
        switch error {
        case .modifierRequired:
            "Include Command, Control, or Option in the shortcut."
        case .unavailable:
            "This shortcut is already in use. Your previous shortcut has been kept."
        case nil:
            hotkey.registrationFailed ? unavailableMessage : nil
        }
    }

    private func loadShortcut() {
        keyCode = hotkey.shortcut.keyCode
        modifiers = hotkey.shortcut.modifiers
    }
}
