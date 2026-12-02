//
//  DataSettingsView.swift
//  Kipple
//
//  Created by Kipple on 2025/07/02.
//

import SwiftUI
import AppKit

struct DataSettingsView: View {
    @AppStorage("maxHistoryItems") private var maxHistoryItems = 300
    let onOpenPaste: () -> Void
    let onOpenDisplayFont: () -> Void
    @State private var showClearHistoryAlert = false
    @State private var showClearSuccessAlert = false
    @State private var showClearErrorAlert = false
    @State private var isClearingHistory = false
    @State private var clearedItemCount = 0
    @ObservedObject private var appSettings = AppSettings.shared
    
    private let clipboardService: any ClipboardServiceProtocol

    @MainActor
    init(
        clipboardService: (any ClipboardServiceProtocol)? = nil,
        onOpenPaste: @escaping () -> Void,
        onOpenDisplayFont: @escaping () -> Void
    ) {
        self.onOpenPaste = onOpenPaste
        self.onOpenDisplayFont = onOpenDisplayFont
        if let service = clipboardService {
            self.clipboardService = service
        } else {
            self.clipboardService = ClipboardServiceProvider.resolve()
        }
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            OpenKippleShortcutSettings()
            SettingsGroup("Manage History") {
                historyLimit
                SettingsRow(label: "History categories") { ManageCategoriesButton() }
                SettingsRow(label: "Open links in history") {
                    ModifierKeyPicker(selection: $appSettings.actionClickModifiers).frame(width: 150)
                }
                SettingsRow(
                    label: "Clear history",
                    description: "Items in custom categories or posted as desktop notes stay."
                ) {
                    Button("Delete…", role: .destructive) { showClearHistoryAlert = true }
                        .disabled(isClearingHistory)
                }
            }
            SettingsLink(title: "Change display font", action: onOpenDisplayFont)
            SettingsLink(title: "Configure pasting when selecting history", action: onOpenPaste)
        }
        .alert("Clear Clipboard History?", isPresented: $showClearHistoryAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Clear History", role: .destructive) {
                clearHistory()
            }
        } message: {
            Text("history.clear.confirmation")
        }
        .alert("History Cleared", isPresented: $showClearSuccessAlert) {
            Button("OK") { }
        } message: {
            Text(clearHistorySuccessMessage(count: clearedItemCount))
        }
        .alert("Could not clear history", isPresented: $showClearErrorAlert) {
            Button("OK") { }
        } message: {
            Text("Please try clearing the history again.")
        }
    }
    
    private var historyLimit: some View {
        SettingsRow(label: "Maximum history items", description: "settings.history.limit.help") {
            HStack {
                TextField(
                    "",
                    value: Binding(
                        get: { Double(maxHistoryItems) },
                        set: { maxHistoryItems = Int(max(10, min(1000, $0))) }
                    ),
                    formatter: makeNumberFormatter(minimum: 10, maximum: 1000)
                )
                .kippleRoundedTextFieldStyle()
                .frame(width: 80)
                .onChange(of: maxHistoryItems) { _, newValue in
                    updateHistoryLimit(newValue)
                }

                Stepper(
                    "",
                    value: Binding(
                        get: { Double(maxHistoryItems) },
                        set: { maxHistoryItems = Int($0) }
                    ),
                    in: 10...1000,
                    step: 10
                )
                .labelsHidden()
            }
        }
    }

    private func clearHistory() {
        guard !isClearingHistory else { return }
        isClearingHistory = true

        Task {
            defer { isClearingHistory = false }
            switch await clipboardService.clearHistory(keepingCategories: true) {
            case let .success(count):
                clearedItemCount = count
                showClearSuccessAlert = true
            case .failure:
                showClearErrorAlert = true
            }
        }
    }

    private func updateHistoryLimit(_ newLimit: Int) {
        // Update ModernClipboardService with new limit
        if let modernService = clipboardService as? ModernClipboardServiceAdapter {
            Task {
                await modernService.setMaxHistoryItems(newLimit)
            }
        }
    }

    private func makeNumberFormatter(minimum: Double, maximum: Double) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimum = NSNumber(value: minimum)
        formatter.maximum = NSNumber(value: maximum)
        formatter.generatesDecimalNumbers = false
        formatter.allowsFloats = false
        return formatter
    }

    private func clearHistorySuccessMessage(count: Int) -> String {
        appSettings.localizedFormat(
            "history.clear.success",
            comment: "Summary after clearing history",
            count
        )
    }
}
