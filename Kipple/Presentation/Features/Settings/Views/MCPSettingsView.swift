import SwiftUI

struct MCPSettingsView: View {
    @ObservedObject private var integration: MCPIntegration
    @State private var message = ""
    @State private var busy = false

    init(integration: MCPIntegration = .shared) {
        _integration = ObservedObject(wrappedValue: integration)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            SettingsGroup("MCP") {
                SettingsRow(label: "Accept connections from AI clients", isOn: $integration.enabled)
                if !integration.status.isEmpty { caption(LocalizedStringKey(integration.status)) }
                VStack(alignment: .leading, spacing: 4) {
                    caption("settings.ai.access.help")
                    caption("Up to 80,000 characters per item.")
                }
            }
            SettingsGroup("Clients") {
                SettingsRow(label: "Codex") {
                    copyButton("Copy add command", format: .codex, successMessage: "Codex add command copied")
                }
                SettingsRow(label: "Claude Code") {
                    copyButton(
                        "Copy add command", format: .claudeCode, successMessage: "Claude Code add command copied"
                    )
                }
                SettingsRow(label: "Other clients") {
                    copyButton("Copy configuration JSON", format: .json, successMessage: "MCP settings (JSON) copied")
                }
            }
            caption("settings.ai.clients.help")
            if !message.isEmpty { caption(LocalizedStringKey(message)) }
        }
    }

    private func copyButton(
        _ title: LocalizedStringKey,
        format: MCPIntegration.ConfigurationFormat,
        successMessage: String
    ) -> some View {
        Button {
            guard !busy else { return }
            busy = true
            message = ""
            Task { @MainActor in
                defer { busy = false }
                let success = await integration.copyConfiguration(for: format)
                message = success ? successMessage : "Configuration copy failed; try again"
            }
        } label: {
            Label(title, systemImage: "doc.on.doc")
                .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(!integration.enabled || busy)
    }

    private func caption(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
