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

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            SettingsGroup("Shortcuts") {
                SettingsRow(label: "Save edited text to history") {
                    HotkeyRecorderField(
                        keyCode: $tempCopyKeyCode, modifierFlags: $tempCopyModifierFlags,
                        onCommit: updateCopyHotkey
                    )
                }
                SettingsRow(label: "Clear the editor text") {
                    HotkeyRecorderField(
                        keyCode: $tempClearKeyCode, modifierFlags: $tempClearModifierFlags,
                        onCommit: updateClearHotkey
                    )
                }
            }
            .id(SettingsSection.editorShortcuts)
            Text("settings.editor.keys.help").font(.caption).foregroundStyle(.secondary)
            SettingsGroup("Display") {
                positionRow
                FontSettingsRows(settings: $fontManager.editorSettings)
            }
        }
        .onAppear {
            tempCopyKeyCode = UInt16(appSettings.editorCopyHotkeyKeyCode)
            tempCopyModifierFlags = NSEvent.ModifierFlags(rawValue: UInt(appSettings.editorCopyHotkeyModifierFlags))
            tempClearKeyCode = UInt16(appSettings.editorClearHotkeyKeyCode)
            tempClearModifierFlags = NSEvent.ModifierFlags(rawValue: UInt(appSettings.editorClearHotkeyModifierFlags))
        }
    }
    
    private var positionRow: some View {
        SettingsRow(label: "Editor position relative to history") {
            Picker(
                "",
                selection: Binding<String>(
                    get: {
                        let current = appSettings.editorPosition
                        if current == "disabled" {
                            return appSettings.editorPositionLastEnabled
                        }
                        return current
                    },
                    set: { newValue in
                        appSettings.editorPosition = newValue
                    }
                )
            ) {
                Text("Top").tag("top")
                Text("Bottom").tag("bottom")
            }
            .pickerStyle(SegmentedPickerStyle())
            .frame(width: 150)
        }
    }

    private func updateCopyHotkey(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags) {
        appSettings.editorCopyHotkeyKeyCode = Int(keyCode)
        appSettings.editorCopyHotkeyModifierFlags = Int(modifiers.rawValue)
        
        NotificationCenter.default.post(
            name: NSNotification.Name("EditorCopyHotkeySettingsChanged"),
            object: nil,
            userInfo: [
                "keyCode": appSettings.editorCopyHotkeyKeyCode,
                "modifierFlags": appSettings.editorCopyHotkeyModifierFlags
            ]
        )
    }
    
    private func updateClearHotkey(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags) {
        appSettings.editorClearHotkeyKeyCode = Int(keyCode)
        appSettings.editorClearHotkeyModifierFlags = Int(modifiers.rawValue)
        
        NotificationCenter.default.post(
            name: NSNotification.Name("EditorClearHotkeySettingsChanged"),
            object: nil,
            userInfo: [
                "keyCode": appSettings.editorClearHotkeyKeyCode,
                "modifierFlags": appSettings.editorClearHotkeyModifierFlags
            ]
        )
    }
}
