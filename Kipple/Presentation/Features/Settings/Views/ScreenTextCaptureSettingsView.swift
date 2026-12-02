import AppKit
import CoreGraphics
import SwiftUI

struct ScreenTextCaptureSettingsView: View {
    var permissionCheck: () -> Bool = CGPreflightScreenCaptureAccess
    let onOpenPermissions: () -> Void
    @State private var tempCaptureKeyCode: UInt16 = 0
    @State private var tempCaptureModifierFlags: NSEvent.ModifierFlags = []
    @State private var hasScreenCapturePermission = false
    @State private var captureHotkeyErrorKey: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            SettingsGroup("Shortcuts") {
                SettingsRow(label: "Select an area to read text", description: "settings.capture.shortcut.help") {
                    HotkeyRecorderField(
                        keyCode: $tempCaptureKeyCode,
                        modifierFlags: $tempCaptureModifierFlags,
                        onUnmodifiedKey: {
                            captureHotkeyErrorKey = "Select a key and modifier to enable the shortcut."
                        },
                        onCommit: updateCaptureHotkey
                    )
                    .disabled(!hasScreenCapturePermission)
                }
                if let captureHotkeyErrorKey {
                    Text(captureHotkeyErrorKey).font(.caption).foregroundStyle(.red)
                }
            }
            SettingsGroup("Screen Recording Permission") {
                HStack {
                    Text("Used to read text on screen")
                    Spacer()
                    PermissionStatusBadge(isGranted: hasScreenCapturePermission)
                    Button("Review Permission…", action: onOpenPermissions)
                }
            }
        }
        .onAppear {
            loadCaptureHotkeyState()
            refreshScreenCapturePermission()
            let saved = KeyCombination(keyCode: tempCaptureKeyCode, modifiers: tempCaptureModifierFlags)
            if GlobalShortcutAction.capture.conflicts(with: saved, in: .standard) {
                captureHotkeyErrorKey = "The selected shortcut is already taken. Try another combination."
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshScreenCapturePermission()
        }
    }

    private func loadCaptureHotkeyState() {
        let shortcut = TextCaptureHotkeyManager.shared.currentHotkey
        tempCaptureKeyCode = shortcut?.keyCode ?? 0
        tempCaptureModifierFlags = shortcut?.modifiers ?? []
    }

    private func updateCaptureHotkey(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        refreshScreenCapturePermission()
        if hasScreenCapturePermission {
            let saved = TextCaptureHotkeyManager.shared.applyHotKey(keyCode: keyCode, modifiers: modifiers)
            captureHotkeyErrorKey = saved ? nil : "The selected shortcut is already taken. Try another combination."
        }
        loadCaptureHotkeyState()
    }

    @MainActor
    private func refreshScreenCapturePermission() {
        let granted = permissionCheck()
        if granted != hasScreenCapturePermission {
            hasScreenCapturePermission = granted
            if granted {
                loadCaptureHotkeyState()
            } else {
                captureHotkeyErrorKey = nil
            }
        }
    }
}
