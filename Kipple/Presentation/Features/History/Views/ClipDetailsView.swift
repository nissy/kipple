import AppKit
import SwiftUI

struct ClipDetailsView: View {
    private let originalItem: ClipItem
    private let editingItemID: UUID?
    private let target: ClipItemEditorWindow.Target
    let onClose: () -> Void
    let onSavingChanged: (Bool) -> Void
    @ObservedObject private var adapter: ModernClipboardServiceAdapter
    @ObservedObject private var categoryStore = UserCategoryStore.shared
    @ObservedObject private var fontManager = FontManager.shared
    @ObservedObject private var appSettings = AppSettings.shared
    private enum Field { case title, content }
    @FocusState private var focused: Field?
    @State private var showsCategoryPicker = false
    @State private var showsDetails = false
    @State private var removedFields: Set<ClipDetailField> = []
    @State private var title: String
    @State private var content: String
    @State private var categoryChanges: [UUID: Bool] = [:]
    @State private var saveError: (any Error)?
    @State private var isSaving = false

    init(
        item: ClipItem?,
        target: ClipItemEditorWindow.Target,
        adapter: ModernClipboardServiceAdapter,
        onClose: @escaping () -> Void,
        onSavingChanged: @escaping (Bool) -> Void
    ) {
        originalItem = item ?? ClipItem(content: "", sourceApp: "Kipple", isFromEditor: true)
        editingItemID = item?.id
        self.target = target
        self.adapter = adapter
        self.onClose = onClose
        self.onSavingChanged = onSavingChanged
        _title = State(initialValue: item?.title ?? "")
        _content = State(initialValue: item?.content ?? "")
    }

    private var currentItem: ClipItem? {
        guard let editingItemID else { return originalItem }
        return adapter.history.first { $0.id == editingItemID }
    }
    private var canSave: Bool { !isSaving && currentItem != nil && (editingItemID != nil || !content.isEmpty) }
    private var editedTitle: String? { title == (originalItem.title ?? "") ? nil : title }
    private var editedContent: String? { content == originalItem.content ? nil : content }

    var body: some View {
        GeometryReader { window in
            let defaultHeight = ClipItemEditorWindow.initialContentSize(for: target).height
            let extraHeight = max(0, window.size.height - defaultHeight)
            VStack(spacing: 0) {
                Text(LocalizedStringKey(target.titleKey))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
                    .allowsHitTesting(false)
                    .accessibilityAddTraits(.isHeader)
                Divider()
                GeometryReader { geometry in
                    ScrollView {
                        if let item = currentItem {
                            editor(for: item, viewportHeight: geometry.size.height, extraHeight: extraHeight)
                        } else {
                            Text("Item unavailable").padding()
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                Divider()
                footer
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.locale, appSettings.appLocale)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let saveError {
                Text(LocalizedStringKey(clipItemEditErrorMessage(saveError))).font(.callout).foregroundStyle(.red)
            }
            HStack(spacing: 10) {
                Spacer()
                Button(action: cancel) { Text("Cancel").frame(minWidth: 66) }
                    .buttonStyle(ClipEditorButtonStyle(fill: .clear, foreground: .primary,
                                                       border: Color(nsColor: .separatorColor), height: 28))
                    .disabled(isSaving)
                Button(action: save) { Text("Save").frame(minWidth: 48) }
                    .buttonStyle(ClipEditorButtonStyle(fill: .accentColor, foreground: .white,
                                                       border: .clear, height: 28))
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canSave)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func editor(for item: ClipItem, viewportHeight: CGFloat, extraHeight: CGFloat) -> some View {
        let minimumHeight = showsDetails ? ClipItemEditorWindow.editorHeight(lines: 3) : ClipItemEditorWindow.editorHeight() + extraHeight
        return VStack(alignment: .leading, spacing: 0) {
            TextField("Title", text: $title)
                .kippleRoundedTextFieldStyle()
                .frame(height: 26)
                .focused($focused, equals: .title)
                .accessibilityLabel(Text("Title"))
                .onChange(of: title) {
                    if case .invalidTitle = saveError as? ClipItemEditError, MCPInputValidation.isValidTitle(title) {
                        saveError = nil
                    }
                }
                .onSubmit { focused = .content }
            bodyField
                .frame(minHeight: minimumHeight, maxHeight: showsDetails ? .infinity : minimumHeight)
                .padding(.top, 6)
            if item.richText != nil, editedContent != nil {
                Text("Content changes are saved as plain text.").font(.caption).foregroundStyle(.secondary)
            }
            categoryRow(for: item)
                .padding(.top, 12)
            Divider().padding(.vertical, 7)
            DisclosureGroup(isExpanded: $showsDetails) {
                metadata(for: item)
            } label: {
                Text("Item metadata")
            }
        }
        .disabled(isSaving)
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .frame(minHeight: viewportHeight, alignment: .topLeading)
    }

    private var bodyField: some View {
        let shape = RoundedRectangle(cornerRadius: KippleGlassMetrics.inputCornerRadius, style: .continuous)
        return SimpleLineNumberView(
            text: $content, font: fontManager.editorFont, isEditable: !isSaving,
            onDoubleClick: nil, onEscape: cancel, onScrollChange: nil
        )
        .focused($focused, equals: .content)
        .accessibilityLabel(Text("Content"))
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color(nsColor: .separatorColor)).allowsHitTesting(false))
    }

    private func categoryRow(for item: ClipItem) -> some View {
        let base = editedContent.map { item.categoryIDs(forDraftContent: $0) } ?? item.categoryIDs
        let selected = categoryStore.assignable().filter { categoryChanges[$0.id] ?? base.contains($0.id) }
        return HStack(spacing: 12) {
            Button {
                showsCategoryPicker = true
            } label: {
                CategoryLabelsLayout(spacing: 10) {
                    if selected.isEmpty {
                        categoryLabel(Text("Categories"), icon: "tag", showsChevron: true)
                    }
                    ForEach(selected) { category in
                        categoryLabel(Text(verbatim: category.name), icon: categoryStore.iconName(for: category),
                                      showsChevron: category.id == selected.last?.id)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text("Edit categories"))
            .accessibilityValue(Text(verbatim: selected.map(\.name).joined(separator: ", ")))
            .popover(isPresented: $showsCategoryPicker) {
                HistoryCategoryChecklist { id in
                    let enabled = base.contains(id)
                    return Binding(
                        get: { categoryChanges[id] ?? enabled },
                        set: { categoryChanges[id] = $0 == enabled ? nil : $0 }
                    )
                }
                .padding(12)
                .frame(width: 250)
            }
            Text("\(content.count.formatted(.number.locale(appSettings.appLocale))) characters")
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
        }
    }

    private func categoryLabel(_ name: Text, icon: String, showsChevron: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            name.lineLimit(1)
            if showsChevron {
                Image(systemName: "chevron.down").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
            }
        }
    }

    private func metadata(for item: ClipItem) -> some View {
        let fields = ClipDetailField.allCases.filter {
            !removedFields.contains($0) && detailValue($0, item: item) != nil
        }
        return VStack(alignment: .leading, spacing: 0) {
            if fields.isEmpty {
                Text("No details").foregroundStyle(.secondary)
            }
            ForEach(fields, id: \.self) { field in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: field.symbol).foregroundStyle(.secondary).frame(width: 18)
                    Text(LocalizedStringKey(field.labelKey))
                        .foregroundStyle(.secondary)
                        .frame(width: 100, alignment: .leading)
                    if field == .sourceLink, let url = item.metadata?.sourceWebURL {
                        HistorySourceLink(url: url, maxLines: 2)
                    } else {
                        Text(verbatim: detailValue(field, item: item) ?? "").textSelection(.enabled)
                    }
                    Spacer(minLength: 4)
                    let action = Text("Remove \(appSettings.localizedString(field.labelKey))")
                    Button {
                        removedFields.insert(field)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .frame(width: 26, height: 21)
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(action)
                    .help(action)
                }
                .padding(.vertical, 4)
                if field != fields.last { Divider() }
            }
        }
        .font(.body)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detailValue(_ field: ClipDetailField, item: ClipItem) -> String? {
        let date: Date?
        switch field {
        case .sourceApp: return HistoryItemPreviewContent.visibleSourceApp(for: item)
        case .windowTitle: return HistoryItemPreviewContent.visibleWindowTitle(for: item)
        case .sourceLink: return item.metadata?.sourceWebURL?.absoluteString
        case .registeredAt: date = editingItemID == nil ? nil : item.metadata?.createdAt
        case .copiedAt: date = editingItemID == nil ? nil : item.copiedAt
        }
        return date?.formatted(.dateTime.locale(appSettings.appLocale).year().month().day().hour().minute())
    }

    private func cancel() {
        guard !isSaving else { return }
        onClose()
    }

    private func save() {
        guard canSave else { return }
        let changes = categoryChanges
        let title = editedTitle
        let content = editedContent
        isSaving = true
        onSavingChanged(true)
        saveError = nil
        Task {
            defer {
                isSaving = false
                onSavingChanged(false)
            }
            do {
                if let editingItemID {
                    try await adapter.updateDetails(
                        itemID: editingItemID, title: title, content: content, categoryChanges: changes, removing: removedFields
                    )
                } else {
                    try await adapter.createHistoryItem(
                        title: title, content: content ?? "", categoryChanges: changes, removing: removedFields
                    )
                }
                onClose()
            } catch {
                if case .categoryUnavailable = error as? ClipItemEditError {
                    let availableIDs = Set(categoryStore.assignable().map(\.id))
                    categoryChanges = categoryChanges.filter { availableIDs.contains($0.key) }
                }
                saveError = error
            }
        }
    }
}

func clipItemEditErrorMessage(_ error: Error) -> String {
    switch error as? ClipItemEditError {
    case .itemUnavailable: "Item unavailable"
    case .invalidTitle: "Enter a title of up to 120 characters."
    case .emptyContent: "Enter some content."
    case .contentTooLong: "History items can contain up to 80,000 characters."
    case .duplicateContent: "Another history item already has this content."
    case .categoryUnavailable: "A selected category is no longer available."
    case .richTextLossRequiresConfirmation: "Saving will remove formatting. Select Save to continue."
    case nil: "Could not save the item. Please try again."
    }
}

struct ClipEditorButtonStyle: ButtonStyle {
    let fill: Color
    let foreground: Color
    let border: Color
    var horizontalPadding: CGFloat = 12
    var height: CGFloat = 32
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: KippleGlassMetrics.inputCornerRadius)
        configuration.label
            .font(.callout.weight(.semibold))
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .foregroundStyle(foreground)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(border).allowsHitTesting(false))
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.45)
    }
}

private extension ClipDetailField {
    var labelKey: String {
        switch self {
        case .sourceApp: "Source application"
        case .windowTitle: "Window title"
        case .sourceLink: "Source Link"
        case .registeredAt: "First registered"
        case .copiedAt: "Copied at"
        }
    }

    var symbol: String {
        switch self {
        case .sourceApp: "square.grid.2x2"
        case .windowTitle: "macwindow"
        case .sourceLink: "link"
        case .registeredAt: "calendar"
        case .copiedAt: "document.on.document"
        }
    }
}
