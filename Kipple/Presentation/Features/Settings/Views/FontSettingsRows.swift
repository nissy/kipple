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
                SearchableFontPicker(selectedFont: fallbackFontBinding, includeNone: true)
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
    
    private var fallbackFontBinding: Binding<String> {
        return Binding(
            get: { settings.fallbackFontNames.first ?? "" },
            set: { newValue in
                if newValue.isEmpty {
                    settings.fallbackFontNames = []
                } else {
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
