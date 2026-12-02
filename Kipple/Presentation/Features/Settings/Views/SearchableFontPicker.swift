import AppKit
import SwiftUI

struct SearchableFontPicker: View {
    @Binding var selectedFont: String
    var includeNone = false

    @ObservedObject private var appSettings = AppSettings.shared
    @State private var isShowingPopover = false
    @State private var searchText = ""
    @State private var choices: [(id: String, name: String)] = []

    private var selectedName: String {
        if selectedFont.isEmpty { return appSettings.localizedString("None") }
        if selectedFont.lowercased() == "system" { return appSettings.localizedString("System") }
        let family = NSFont(name: selectedFont, size: NSFont.systemFontSize)?.familyName ?? selectedFont
        return appSettings.localizedString(family)
    }

    private var filteredChoices: [(id: String, name: String)] {
        guard !searchText.isEmpty else { return choices }
        return choices.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) || $0.id.localizedCaseInsensitiveContains(searchText)
        }
    }

    private func openList() {
        let fonts = FontManager.availableFontFamilies().map { font in
            (id: font.fontName, name: appSettings.localizedString(font.familyName))
        }
        let first = includeNone
            ? ("", appSettings.localizedString("None"))
            : ("System", appSettings.localizedString("System"))
        choices = [first] + fonts.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        searchText = ""
        isShowingPopover = true
    }

    var body: some View {
        Button(action: openList) {
            HStack {
                Text(verbatim: selectedName)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down").font(.caption).accessibilityHidden(true)
            }
        }
        .popover(isPresented: $isShowingPopover) {
            VStack(spacing: 0) {
                TextField(appSettings.localizedString("Search fonts…"), text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .padding(8)
                Divider()
                let matches = filteredChoices
                if matches.isEmpty {
                    Text(verbatim: appSettings.localizedString("No matching fonts"))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let currentName = selectedName
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(matches, id: \.id) { choice in
                                let isSelected = choice.name == currentName
                                Button {
                                    selectedFont = choice.id
                                    isShowingPopover = false
                                } label: {
                                    HStack {
                                        Text(verbatim: choice.name)
                                        Spacer()
                                        if isSelected {
                                            Image(systemName: "checkmark").accessibilityHidden(true)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                    }
                }
            }
            .frame(width: 260, height: 320)
        }
    }
}
