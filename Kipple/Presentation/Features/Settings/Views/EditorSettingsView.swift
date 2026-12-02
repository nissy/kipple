//
//  EditorSettingsView.swift
//  Kipple
//
//  Created by Kipple on 2025/07/02.
//

import SwiftUI
import AppKit

struct EditorSettingsView: View {
    @ObservedObject private var appSettings = AppSettings.shared
    @ObservedObject private var fontManager = FontManager.shared
    @State private var tempCopyKeyCode: UInt16 = 0
    @State private var tempCopyModifierFlags: NSEvent.ModifierFlags = []
    @State private var tempClearKeyCode: UInt16 = 0
    @State private var tempClearModifierFlags: NSEvent.ModifierFlags = []

    @State private var shortcutError: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            SettingsGroup("Shortcuts") {
                SettingsRow(label: "Save edited text to history") {
                    HotkeyRecorderField(
                        keyCode: $tempCopyKeyCode, modifierFlags: $tempCopyModifierFlags,
                        onMissingModifier: missingModifier
                    ) { updateShortcut($0, $1, for: .save) }
                }
                SettingsRow(label: "Clear the editor text") {
                    HotkeyRecorderField(
                        keyCode: $tempClearKeyCode, modifierFlags: $tempClearModifierFlags,
                        onMissingModifier: missingModifier
                    ) { updateShortcut($0, $1, for: .clear) }
                }
                if let shortcutError {
                    Text(shortcutError).font(.caption).foregroundStyle(.red)
                }
            }
            .id(SettingsSection.editorShortcuts)
            Text("settings.editor.keys.help").font(.caption).foregroundStyle(.secondary)
            SettingsGroup("Display") {
                positionRow
                FontSettingsRows(settings: $fontManager.editorSettings)
            }
        }
        .onAppear(perform: loadShortcuts)
    }

    private var positionRow: some View {
        SettingsRow(label: "Editor position relative to history") {
            Picker(
                "",
                selection: $appSettings.preferredEditorPosition
            ) {
                Text("Top").tag("top")
                Text("Bottom").tag("bottom")
            }
            .pickerStyle(SegmentedPickerStyle())
            .frame(width: 150)
        }
    }

    private func missingModifier() {
        shortcutError = "Include Command, Control, or Option in the shortcut."
    }

    private func loadShortcuts() {
        let save = appSettings.editorShortcut(.save)
        let clear = appSettings.editorShortcut(.clear)
        (tempCopyKeyCode, tempCopyModifierFlags) = (save.keyCode, save.modifiers)
        (tempClearKeyCode, tempClearModifierFlags) = (clear.keyCode, clear.modifiers)
    }

    private func updateShortcut(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags, for action: AppSettings.EditorHotkey) {
        let saved = appSettings.setEditorShortcut(KeyCombination(keyCode: code, modifiers: modifiers), for: action)
        shortcutError = saved ? nil : "This shortcut is already in use. Your previous shortcut has been kept."
        loadShortcuts()
    }
}
