#if canImport(Sparkle)
import Sparkle
import SwiftUI

struct UpdateSettingsView: View {
    let updater: SPUUpdater
    @State private var canCheckForUpdates = false
    @State private var automaticallyChecksForUpdates = false

    var body: some View {
        SettingsGroup("Software Update") {
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                SettingsRow(label: "Current version", value: version)
            }
            SettingsRow(label: "Automatically check for updates", isOn: Binding(
                get: { automaticallyChecksForUpdates },
                set: { updater.automaticallyChecksForUpdates = $0 }
            ))
            Button("Check for Updates…") { updater.checkForUpdates() }
                .disabled(!canCheckForUpdates)
        }
        .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheckForUpdates = $0 }
        .onReceive(updater.publisher(for: \.automaticallyChecksForUpdates)) { automaticallyChecksForUpdates = $0 }
    }
}
#endif
