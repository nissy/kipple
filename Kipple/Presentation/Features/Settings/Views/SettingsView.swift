//
//  SettingsView.swift
//  Kipple
//
//  Created by Kipple on 2025/06/28.
//

import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var fontManager = FontManager.shared
    @ObservedObject private var appSettings = AppSettings.shared
    @FocusState private var focusedCategory: SettingsViewModel.Tab?
    @State private var destinationSection: SettingsSection?
    private let mcpIntegration: MCPIntegration

    init(viewModel: SettingsViewModel = SettingsViewModel(), mcpIntegration: MCPIntegration = .shared) {
        _viewModel = ObservedObject(wrappedValue: viewModel)
        self.mcpIntegration = mcpIntegration
    }

    var body: some View {
        content
            .environment(\.locale, appSettings.appLocale)
    }

    private var content: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
                        VStack(alignment: .leading, spacing: 6) {
                            Label {
                                Text(LocalizedStringKey(viewModel.selectedTab.titleKey))
                            } icon: {
                                Image(systemName: viewModel.selectedTab.symbolName)
                                    .imageScale(.small)
                                    .foregroundStyle(.primary)
                                    .accessibilityHidden(true)
                            }
                            .font(.system(size: 18, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                            if let introduction = viewModel.selectedTab.introduction {
                                Text(introduction).foregroundStyle(.secondary)
                            }
                        }
                        tabContent
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 25)
                    .padding(.vertical, 20)
                }
                .id(viewModel.selectedTab)
                .task(id: viewModel.selectedTab) {
                    if let section = destinationSection, section.tab == viewModel.selectedTab {
                        proxy.scrollTo(section, anchor: .top)
                        destinationSection = nil
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
        .frame(
            minWidth: SettingsLayoutMetrics.minimumSize.width, idealWidth: SettingsLayoutMetrics.preferredSize.width,
            minHeight: SettingsLayoutMetrics.minimumSize.height, idealHeight: SettingsLayoutMetrics.preferredSize.height
        )
        .sheet(isPresented: $viewModel.showingAddFallbackSheet) {
            AddFallbackFontSheet(
                selectedFont: $viewModel.selectedFallbackFont,
                availableFonts: viewModel.availableFonts,
                onAdd: {
                    if !viewModel.selectedFallbackFont.isEmpty {
                        fontManager.editorSettings.fallbackFontNames.append(viewModel.selectedFallbackFont)
                    }
                    viewModel.showingAddFallbackSheet = false
                },
                onCancel: {
                    viewModel.showingAddFallbackSheet = false
                }
            )
        }
        .alert("Launch at Login Error", isPresented: $viewModel.showLaunchAtLoginError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(viewModel.launchAtLoginErrorMessage)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch viewModel.selectedTab {
        case .clipboard:
            DataSettingsView { navigate(to: .historyPaste) }
        case .paste:
            PasteSettingsView { navigate(to: .accessibility) }
        case .capture:
            ScreenTextCaptureSettingsView { navigate(to: .screenRecording) }
        case .comparison:
            TextComparisonSettingsView()
        case .desktopNotes:
            DesktopNoteSettingsView { navigate(to: .editorShortcuts) }
        case .editor:
            EditorSettingsView()
        case .ai:
            MCPSettingsView(integration: mcpIntegration)
        case .general:
            GeneralSettingsView()
        case .permission:
            PermissionsSettingsView()
        case .about:
            AboutView { viewModel.selectedTab = .permission }
        }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                sidebarSection("Features", tabs: SettingsViewModel.Tab.features)
                sidebarSection("App Environment", tabs: SettingsViewModel.Tab.environment)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 15)
        }
        .frame(width: SettingsLayoutMetrics.sidebarWidth)
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Settings categories"))
        .onMoveCommand { direction in
            let tabs = SettingsViewModel.Tab.allCases
            guard let focusedCategory, let index = tabs.firstIndex(of: focusedCategory) else { return }
            let offset: Int
            switch direction {
            case .up: offset = -1
            case .down: offset = 1
            default: return
            }
            let next = min(max(index + offset, 0), tabs.count - 1)
            viewModel.selectedTab = tabs[next]
            self.focusedCategory = tabs[next]
        }
    }

    private func sidebarSection(_ title: LocalizedStringKey, tabs: [SettingsViewModel.Tab]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 10)
                .accessibilityAddTraits(.isHeader)
            ForEach(tabs, id: \.self) { tab in
                let selected = tab == viewModel.selectedTab
                Button {
                    viewModel.selectedTab = tab
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: tab.symbolName).frame(width: 18)
                        Text(LocalizedStringKey(tab.titleKey))
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .foregroundStyle(selected ? Color.white : .primary)
                    .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focusedCategory, equals: tab)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("settings.category." + tab.rawValue)
            }
        }
    }

    private func navigate(to section: SettingsSection) {
        destinationSection = section
        viewModel.selectedTab = section.tab
    }
}

enum SettingsSection: Hashable {
    case historyPaste, editorShortcuts, screenRecording, accessibility

    var tab: SettingsViewModel.Tab {
        switch self {
        case .historyPaste: .paste
        case .editorShortcuts: .editor
        case .screenRecording, .accessibility: .permission
        }
    }
}

private struct GlassView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let isActive: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .withinWindow
        view.state = isActive ? .active : .inactive
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = .withinWindow
        nsView.state = isActive ? .active : .inactive
        nsView.isEmphasized = true
    }
}

// MARK: - Add Fallback Font Sheet
struct AddFallbackFontSheet: View {
    @Binding var selectedFont: String
    let availableFonts: [String]
    let onAdd: () -> Void
    let onCancel: () -> Void
    @Environment(\.controlActiveState) private var controlActiveState
    
    var body: some View {
        VStack(spacing: 14) {
            // Header
            HStack {
                ZStack {
                    Circle()
                        .fill(LinearGradient(
                            colors: [Color.indigo, Color.indigo.opacity(0.7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .frame(width: 36, height: 36)
                        .shadow(color: Color.indigo.opacity(0.3), radius: 4, y: 2)
                    
                    Image(systemName: "textformat")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white)
                }
                
                Text("Add Fallback Font")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.primary)
                
                Spacer()
            }
            
            Divider()
            
            // Font Picker
            VStack(alignment: .leading, spacing: 8) {
                Text("Select a font to add as fallback")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                
                Picker("", selection: $selectedFont) {
                    let usedFonts = Set([FontManager.shared.editorSettings.primaryFontName] +
                                        FontManager.shared.editorSettings.fallbackFontNames)
                    ForEach(availableFonts.filter { !usedFonts.contains($0) }, id: \.self) { fontName in
                        Text(fontName)
                            .tag(fontName)
                            .font(.system(size: 12))
                    }
                }
                .pickerStyle(MenuPickerStyle())
                .frame(maxWidth: .infinity)
            }
            
            Spacer()
            
            // Buttons
            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.escape)
                
                Spacer()
                
                Button("Add Font", action: onAdd)
                    .keyboardShortcut(.return)
                    .disabled(selectedFont.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360, height: 220)
        .background(
            ZStack {
                GlassView(
                    material: controlActiveState == .inactive ? .underWindowBackground : .menu,
                    isActive: controlActiveState != .inactive
                )
                .allowsHitTesting(false)
                LinearGradient(
                    colors: [
                        Color.white.opacity(controlActiveState == .inactive ? 0.64 : 0.82),
                        Color.white.opacity(controlActiveState == .inactive ? 0.56 : 0.74)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
                Color.accentColor
                    .opacity(controlActiveState == .inactive ? 0.02 : 0.05)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        )
    }
}
