import SwiftUI

struct FontSettingsRows: View {
    @Binding var settings: FontSettings
    
    var body: some View {
        Group {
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
