import SwiftUI

struct FontSettingsView: View {
    @ObservedObject private var fontManager = FontManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            fontSection("History and note display", description: "settings.font.display.help",
                        settings: $fontManager.historySettings)
                .id(SettingsSection.displayFont)
            fontSection("Text editing", description: "settings.font.editing.help",
                        settings: $fontManager.editorSettings)
                .id(SettingsSection.editingFont)
        }
    }

    private func fontSection(
        _ title: LocalizedStringKey,
        description: LocalizedStringKey,
        settings: Binding<FontSettings>
    ) -> some View {
        SettingsGroup(title, description: description) {
            FontSettingsRows(settings: settings)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title))
    }
}

private struct FontSettingsRows: View {
    @Binding var settings: FontSettings
    
    var body: some View {
        Group {
            SettingsRow(label: "Font size") {
                HStack {
                    TextField("", value: $settings.primaryFontSize, formatter: makeFontSizeFormatter())
                        .kippleRoundedTextFieldStyle()
                        .frame(width: 50)
                    
                    Stepper("", value: $settings.primaryFontSize, in: 10...24, step: 1)
                        .labelsHidden()
                    
                    Text("pt")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
            }

            SettingsRow(label: "Font") {
                SearchableFontPicker(selectedFont: $settings.primaryFontName)
                    .frame(width: 200)
            }

            SettingsRow(label: "Fallback font", description: "settings.font.fallback.help") {
                VStack(alignment: .leading) {
                    ForEach(0..<max(1, settings.fallbackFontNames.count), id: \.self) { index in
                        SearchableFontPicker(selectedFont: fallbackFont(at: index), includeNone: true)
                    }
                }
                .frame(width: 200)
            }
        }
    }
    
    // MARK: - Helper Properties
    
    private func fallbackFont(at index: Int) -> Binding<String> {
        Binding(
            get: {
                settings.fallbackFontNames.indices.contains(index) ? settings.fallbackFontNames[index] : ""
            },
            set: { newValue in
                if settings.fallbackFontNames.indices.contains(index) {
                    if newValue.isEmpty {
                        settings.fallbackFontNames.remove(at: index)
                    } else {
                        settings.fallbackFontNames[index] = newValue
                    }
                } else if index == 0, !newValue.isEmpty {
                    settings.fallbackFontNames = [newValue]
                }
            }
        )
    }
    
    private func makeFontSizeFormatter() -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimum = 10
        formatter.maximum = 24
        formatter.generatesDecimalNumbers = false
        formatter.allowsFloats = false
        return formatter
    }
}
