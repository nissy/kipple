import AppKit
import SwiftUI

struct TextComparisonSettingsView: View {
    @ObservedObject private var appSettings = AppSettings.shared

    var body: some View {
        let sample = TextComparison(
            clipboard: appSettings.localizedString("settings.compare.before"),
            selection: appSettings.localizedString("settings.compare.after")
        )
        let activeDifference = sample.activeDifference(at: 0)
        SettingsGroup("Comparison Preview") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 16) {
                    heading("Comparison Clipboard")
                    heading("Comparison Selection")
                }
                ForEach(sample.rows.indices, id: \.self) { index in
                    let row = sample.rows[index]
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        sampleCell(row.left, activeDifference: activeDifference)
                        sampleCell(row.right, activeDifference: activeDifference)
                    }
                }
            }
            .padding(.vertical, 5)
        }
        SettingsGroup("Shortcuts") {
            ClipboardActionHotkeyRow(
                hotkey: .comparison, label: "Compare selected text with the clipboard",
                unavailableMessage: "The comparison shortcut is unavailable. Choose a different shortcut."
            )
        }
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sampleCell(_ line: TextComparison.Line?, activeDifference: Int?) -> some View {
        Group {
            if let line {
                ComparisonLineText(line: line, activeDifference: activeDifference)
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
