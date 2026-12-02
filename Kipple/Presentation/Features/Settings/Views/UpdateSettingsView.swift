import SwiftUI
#if canImport(Sparkle)
import Sparkle
#endif

struct UpdateSettingsView: View {
    #if canImport(Sparkle)
    private let updater = AppUpdater.controller?.updater
    @State private var canCheckForUpdates = false
    @State private var automaticallyChecksForUpdates = false
    #endif

    var body: some View {
        SettingsGroup("Software Update") {
            SettingsRow(label: "Current version") {
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Text(version).foregroundStyle(.secondary)
                }
                #if canImport(Sparkle)
                if let updater {
                    Button("Check for Updates…") { updater.checkForUpdates() }.disabled(!canCheckForUpdates)
                }
                #endif
            }
            #if canImport(Sparkle)
            if let updater {
                SettingsRow(
                    label: "Automatically check for updates",
                    description: "settings.updates.help",
                    isOn: Binding(
                        get: { automaticallyChecksForUpdates },
                        set: { updater.automaticallyChecksForUpdates = $0 }
                    )
                )
                .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheckForUpdates = $0 }
                .onReceive(updater.publisher(for: \.automaticallyChecksForUpdates)) {
                    automaticallyChecksForUpdates = $0
                }
            }
            #endif
        }
    }
}
