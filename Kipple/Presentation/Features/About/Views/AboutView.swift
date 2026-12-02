import SwiftUI

struct AboutView: View {
    let onOpenPermissions: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("about.history.storage").font(.title3.weight(.semibold))
                Text("about.history.network")
            }

            detail("Screen Text Capture", explanation: "about.capture")
            detail("AI Integration", explanation: "about.ai")
            detail("Usage Data", explanation: "about.usage")

            SettingsLink(title: "Review permissions", action: onOpenPermissions)
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detail(_ title: LocalizedStringKey, explanation: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(explanation)
        }
    }

    private var footer: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                   let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String {
                    Text(verbatim: "Kipple \(version)  ·  \(copyright)")
                }
                if let date = Bundle.main.object(forInfoDictionaryKey: "KippleBuildDate") as? String {
                    Text("Built: \(date)")
                }
            }
            .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let url = URL(string: "https://github.com/nissy/Kipple") {
                Link(destination: url) {
                    Label("View on GitHub", systemImage: "arrow.up.right")
                }
            }
        }
        .font(.footnote)
    }
}
