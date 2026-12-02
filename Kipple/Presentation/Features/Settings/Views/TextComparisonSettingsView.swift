import AppKit
import SwiftUI

struct TextComparisonSettingsView: View {
    var body: some View {
        SettingsGroup("Comparison Preview") {
            HStack(spacing: 14) {
                example("Comparison Clipboard", sample: "settings.compare.before", change: "settings.compare.removed",
                        color: .red)
                Divider()
                example("Comparison Selection", sample: "settings.compare.after", change: "settings.compare.added",
                        color: .green)
            }
        }
        SettingsGroup("Shortcuts") {
            ClipboardActionHotkeyRow(
                hotkey: .comparison, label: "Compare selected text with the clipboard",
                unavailableMessage: "The comparison shortcut is unavailable. Choose a different shortcut."
            )
        }
    }

    @ObservedObject private var appSettings = AppSettings.shared

    private func example(
        _ title: LocalizedStringKey,
        sample: String,
        change: String,
        color: Color
    ) -> some View {
        var text = AttributedString(appSettings.localizedString(sample))
        if let range = text.range(of: appSettings.localizedString(change)) {
            text[range].backgroundColor = color.opacity(0.22)
            if change == "settings.compare.removed" {
                text[range].strikethroughStyle = .single
            } else {
                text[range].underlineStyle = .single
            }
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 5)
    }
}

struct ClipboardActionHotkeyRow: View {
    @ObservedObject var hotkey: ClipboardActionHotkey
    let label: LocalizedStringKey
    var description: LocalizedStringKey?
    let unavailableMessage: LocalizedStringKey
    @State private var keyCode: UInt16 = 0
    @State private var modifiers: NSEvent.ModifierFlags = []
    @State private var error: ClipboardActionHotkey.ConfigurationError?

    var body: some View {
        Group {
            SettingsRow(label: label, description: description) {
                HotkeyRecorderField(
                    keyCode: $keyCode, modifierFlags: $modifiers,
                    onMissingModifier: { error = .modifierRequired },
                    onCommit: { keyCode, modifiers in
                        error = hotkey.apply(keyCode: keyCode, modifiers: modifiers)
                        loadShortcut()
                    }
                )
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
