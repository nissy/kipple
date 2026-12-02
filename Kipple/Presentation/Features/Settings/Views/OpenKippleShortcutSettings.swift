import AppKit
import SwiftUI

struct OpenKippleShortcutSettings: View {
    var manager: SimplifiedHotkeyManager = .shared
    @State private var keyCode: UInt16 = 0
    @State private var modifiers: NSEvent.ModifierFlags = []
    @State private var error: LocalizedStringKey?

    var body: some View {
        SettingsGroup("Shortcuts") {
            SettingsRow(label: "Open the Kipple main window", description: "settings.history.shortcut.help") {
                HotkeyRecorderField(
                    keyCode: $keyCode,
                    modifierFlags: $modifiers,
                    onMissingModifier: { error = "Include Command, Control, or Option in the shortcut." },
                    onCommit: updateHotkey
                )
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .onAppear {
            loadHotkey()
            if manager.hasShortcutConflict {
                error = "The selected shortcut is already taken. Try another combination."
            }
        }
    }

    private func loadHotkey() {
        let active = manager.getEnabled() ? manager.getHotkey() : nil
        keyCode = active?.keyCode ?? 0
        modifiers = active?.modifiers ?? []
    }

    private func updateHotkey(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        let saved = manager.applyShortcut(KeyCombination(keyCode: keyCode, modifiers: modifiers))
        error = saved ? nil : "This shortcut is already in use. Your previous shortcut has been kept."
        loadHotkey()
    }
}
