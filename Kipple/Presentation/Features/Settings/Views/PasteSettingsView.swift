import AppKit
import SwiftUI

struct PasteSettingsView: View {
    @ObservedObject var plainTextHotkey: PlainTextPasteHotkey = .shared
    let onOpenPermissions: () -> Void
    @AppStorage("historySelectPaste") private var historySelectPaste = false
    @State private var plainTextKeyCode: UInt16 = 9
    @State private var plainTextModifiers: NSEvent.ModifierFlags = [.command, .shift]
    @State private var plainTextHotkeyError: PlainTextPasteHotkey.ConfigurationError?

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            pasteSection
            SettingsGroup("Paste from History") {
                SettingsRow(
                    label: "Paste the selected item into the previous app",
                    description: "settings.paste.selection.help",
                    isOn: $historySelectPaste
                )
                .disabled(!plainTextHotkey.hasAccessibilityPermission)
            }
            .id(SettingsSection.historyPaste)
            DisclosureGroup("How to paste several history items in order") {
                Text("settings.paste.queue.help")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 5)
            }
        }
        .onAppear {
            plainTextHotkey.refreshPermission()
            loadPlainTextHotkey()
        }
        .onChange(of: plainTextHotkey.hasAccessibilityPermission) { _, _ in
            plainTextHotkeyError = nil
            loadPlainTextHotkey()
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                plainTextHotkey.refreshPermission()
            }
        }
    }

    private var pasteSection: some View {
        SettingsGroup("Shortcuts") {
            SettingsRow(label: "Format when pressing ⌘V", description: "settings.paste.format.help") {
                Picker("Format when pressing ⌘V", selection: Binding(
                    get: { plainTextHotkey.swapsPasteFormatting },
                    set: { format in
                        // AppKit can change the segment during a SwiftUI update. Commit after that update finishes.
                        DispatchQueue.main.async {
                            plainTextHotkeyError = plainTextHotkey.setSwapsPasteFormatting(format)
                        }
                    }
                )) {
                    Text("Formatted").tag(false)
                    Text("Unformatted").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 170)
                .disabled(!plainTextHotkey.hasAccessibilityPermission || plainTextHotkey.shortcut == .disabled)
            }
            SettingsRow(label: plainTextHotkey.swapsPasteFormatting ? "Key to paste with formatting" :
                            "Key to paste as plain text") {
                HotkeyRecorderField(
                    keyCode: $plainTextKeyCode,
                    modifierFlags: $plainTextModifiers,
                    allowsRecording: plainTextHotkey.hasAccessibilityPermission,
                    onMissingModifier: { plainTextHotkeyError = .modifierRequired },
                    onCommit: updatePlainTextHotkey
                )
            }
            if !plainTextHotkey.hasAccessibilityPermission {
                Text(plainTextHotkeyErrorMessage(.permissionRequired))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Permission Settings", action: onOpenPermissions)
                    .controlSize(.small)
            } else if let plainTextHotkeyError {
                Text(plainTextHotkeyErrorMessage(plainTextHotkeyError))
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if plainTextHotkey.registrationFailed {
                Text("The paste shortcut is unavailable. Check for a conflicting shortcut in another app.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func loadPlainTextHotkey() {
        plainTextKeyCode = plainTextHotkey.shortcut.keyCode
        plainTextModifiers = plainTextHotkey.shortcut.modifiers
    }

    private func updatePlainTextHotkey(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        plainTextHotkeyError = plainTextHotkey.apply(keyCode: keyCode, modifiers: modifiers)
        loadPlainTextHotkey()
    }

    private func plainTextHotkeyErrorMessage(_ error: PlainTextPasteHotkey.ConfigurationError) -> LocalizedStringKey {
        switch error {
        case .permissionRequired:
            "Allow \(Text(AccessibilityPermissionLabel.title)) to configure and use paste shortcuts."
        case .modifierRequired:
            "Include Command, Control, or Option in the shortcut."
        case .shortcutUnavailable:
            "This shortcut is already in use. Your previous shortcut has been kept."
        }
    }
}
