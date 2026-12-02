import SwiftUI

struct CategoryPopoverAction {
    var handler: @MainActor (UUID?, Bool) -> Void

    @MainActor func callAsFunction(_ id: UUID?, _ presented: Bool) { handler(id, presented) }
}

extension EnvironmentValues {
    @Entry var categoryPopoverChanged = CategoryPopoverAction { _, _ in }
}

struct HistoryCategoryMenu: View {
    let itemID: UUID
    let categoryIDs: Set<UUID>
    let isSelected: Bool
    let onChangeCategory: ((ClipCategoryChange) async throws -> Void)?
    let onOpenCategoryManager: (() -> Void)?
    var showsTitle = false
    @ObservedObject private var store = UserCategoryStore.shared
    @Environment(\.categoryPopoverChanged) private var presentationChanged
    @State private var isPresented = false
    @State private var isSaving = false
    @State private var saveError = false

    var body: some View {
        let categories = store.categories(forIDs: categoryIDs)
        Button {
            presentationChanged(itemID, true)
            isPresented = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.iconName(for: categories))
                    .font(.system(size: 12, weight: .medium))
                    .overlay(alignment: .bottomTrailing) {
                        if categories.count > 1 {
                            let countLabel = Text("\(categories.count)")
                                .font(.system(size: 8, weight: .bold))
                                .fixedSize()
                            if categories.count < 10 {
                                countLabel.frame(width: 0, alignment: .leading).offset(x: 1, y: 2)
                            } else {
                                countLabel.offset(y: 8)
                            }
                        }
                    }
                    .frame(
                        width: showsTitle ? 20 : MainViewMetrics.HistoryColumns.rowCategoryWidth,
                        height: MainViewMetrics.HistoryColumns.controlColumnWidth
                    )
                if showsTitle {
                    Text("Categories")
                        .font(.system(size: 12))
                        .foregroundStyle(.primary)
                        .fixedSize()
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? Color.primary : KippleButtonAppearance.inactiveForeground)
        .accessibilityLabel(Text("Edit categories"))
        .accessibilityValue(Text(verbatim: categoryNames(categories)))
        .help(categoryNames(categories))
        .popover(isPresented: $isPresented, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Edit categories").font(.headline)
                Text("Select multiple categories. Automatic categories can also be removed.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HistoryCategoryChecklist { id in
                    Binding(get: { categoryIDs.contains(id) }, set: { update(.set(id, enabled: $0)) })
                }
                .disabled(isSaving || onChangeCategory == nil)
                if saveError {
                    Text("Could not save categories. Please try again.").font(.caption).foregroundStyle(.red)
                }
                Divider()
                HStack {
                    Button("Manage Categories…") {
                        onOpenCategoryManager?()
                        isPresented = false
                    }
                    Spacer()
                    Button("Clear") { update(.clear) }
                        .disabled(categoryIDs.isEmpty || isSaving || onChangeCategory == nil)
                }
            }.padding(16).frame(width: 300)
        }
        .onChange(of: isPresented) { _, presented in
            if !presented { presentationChanged(itemID, false) }
        }
        .onDisappear { if isPresented { presentationChanged(itemID, false) } }
    }

    private func update(_ change: ClipCategoryChange) {
        guard let onChangeCategory, !isSaving else { return }
        isSaving = true
        saveError = false
        Task { @MainActor in
            defer { isSaving = false }
            do { try await onChangeCategory(change) } catch { saveError = true }
        }
    }

    private func categoryNames(_ categories: [UserCategory]) -> String {
        categories.isEmpty ? store.noneCategory().name : categories.map(\.name).joined(separator: ", ")
    }
}

struct HistoryCategoryChecklist: View {
    let selection: (UUID) -> Binding<Bool>
    @ObservedObject private var store = UserCategoryStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(store.assignable()) { category in
                    Toggle(isOn: selection(category.id)) {
                        Label(category.name, systemImage: store.iconName(for: category))
                    }
                    .toggleStyle(.checkbox)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(2)
        }
        .frame(maxHeight: 280)
    }
}
