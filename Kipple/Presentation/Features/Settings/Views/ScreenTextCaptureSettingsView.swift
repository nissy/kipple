import AppKit
import Combine
import SwiftUI

struct ScreenTextCaptureSettingsView: View {
    @ObservedObject var manager = TextCaptureHotkeyManager.shared
    let onOpenPermissions: () -> Void
    @State private var tempCaptureKeyCode: UInt16 = 0
    @State private var tempCaptureModifierFlags: NSEvent.ModifierFlags = []
    @State private var captureHotkeyErrorKey: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            SettingsGroup("Shortcuts") {
                SettingsRow(label: "Select an area to read text", description: "settings.capture.shortcut.help") {
                    HotkeyRecorderField(
                        keyCode: $tempCaptureKeyCode,
                        modifierFlags: $tempCaptureModifierFlags,
                        allowsRecording: manager.hasPermission,
                        onMissingModifier: {
                            captureHotkeyErrorKey = "Include Command, Control, or Option in the shortcut."
                        },
                        onCommit: updateCaptureHotkey
                    )
                }
                if let captureHotkeyErrorKey {
                    Text(captureHotkeyErrorKey).font(.caption).foregroundStyle(.red)
                } else if manager.registrationFailed {
                    Text("The selected shortcut is already taken. Try another combination.")
                        .font(.caption).foregroundStyle(.red)
                }
            }
            SettingsGroup("Screen Recording Permission") {
                HStack {
                    Text("Used to read text on screen")
                    Spacer()
                    PermissionStatusBadge(isGranted: manager.hasPermission)
                    Button("Review Permission…", action: onOpenPermissions)
                }
            }
        }
        .onAppear {
            loadCaptureHotkeyState()
            manager.refreshMonitoring()
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            manager.refreshMonitoring()
        }
        .onChange(of: manager.hasPermission) { _, granted in
            if !granted { captureHotkeyErrorKey = nil }
        }
    }

    private func loadCaptureHotkeyState() {
        let shortcut = manager.currentHotkey
        tempCaptureKeyCode = shortcut?.keyCode ?? 0
        tempCaptureModifierFlags = shortcut?.modifiers ?? []
    }

    private func updateCaptureHotkey(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        manager.refreshMonitoring()
        if manager.hasPermission || (keyCode == 0 && modifiers.isEmpty) {
            let saved = manager.applyHotKey(keyCode: keyCode, modifiers: modifiers)
            captureHotkeyErrorKey = saved ? nil : "The selected shortcut is already taken. Try another combination."
        }
        loadCaptureHotkeyState()
    }
}
