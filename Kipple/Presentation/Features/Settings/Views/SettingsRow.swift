import SwiftUI

struct SettingsRow<Content: View>: View {
    let label: LocalizedStringKey
    var description: LocalizedStringKey?
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                if let description {
                    Text(description).font(.caption).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            content()
        }
        .frame(minHeight: 22)
        .accessibilityElement(children: .contain)
    }
}

extension SettingsRow where Content == AnyView {
    init(label: LocalizedStringKey, description: LocalizedStringKey? = nil, isOn: Binding<Bool>) {
        self.init(label: label, description: description) {
            AnyView(Toggle(label, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small))
        }
    }
}
