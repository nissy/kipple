import AppKit
import SwiftUI

struct GeneralSettingsView: View {
    @ObservedObject private var launchAtLogin = LaunchAtLogin.shared
    @ObservedObject private var appSettings = AppSettings.shared
    @AppStorage("windowAnimation") private var windowAnimation = "none"

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            startupSection
            SettingsGroup("Display") {
                SettingsRow(label: "App Language") {
                    Picker("App Language", selection: $appSettings.appLanguage) {
                        ForEach(AppSettings.LanguageOption.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }
                SettingsRow(label: "Window Animation") {
                    Picker("Window Animation", selection: $windowAnimation) {
                        Text("None").tag("none")
                        Text("Fade").tag("fade")
                        Text("Slide").tag("slide")
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }
            }
            UpdateSettingsView()
        }
        .onAppear { launchAtLogin.checkStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLogin.checkStatus()
        }
    }

    private var startupSection: some View {
        SettingsGroup("Startup") {
            SettingsRow(
                label: "Launch at login",
                isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.setEnabled($0) })
            )
            if launchAtLogin.status == .requiresApproval {
                SettingsRow(
                    label: "Approval required",
                    description: "Allow Kipple in Login Items to launch at login."
                ) {
                    Button("Open System Settings") { launchAtLogin.openSystemSettings() }
                }
            } else if launchAtLogin.status == .notFound {
                Text("The login item could not be found. Move Kipple to Applications and try again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
