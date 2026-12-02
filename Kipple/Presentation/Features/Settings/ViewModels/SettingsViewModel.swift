//
//  SettingsViewModel.swift
//  Kipple
//
//  Created by Kipple on 2025/07/02.
//

import SwiftUI
import Combine
import AppKit

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var selectedTab: Tab = .clipboard
    @Published var showLaunchAtLoginError = false
    @Published var launchAtLoginErrorMessage = ""
    @Published var showingAddFallbackSheet = false
    @Published var selectedFallbackFont = ""
    @Published var availableFonts: [String] = []
    
    private var cancellables = Set<AnyCancellable>()
    
    init() {
        setupObservers()
        loadAvailableFonts()
    }
    
    private func setupObservers() {
        NotificationCenter.default.publisher(for: NSNotification.Name("LaunchAtLoginError"))
            .sink { [weak self] notification in
                if let errorMessage = notification.userInfo?["error"] as? String {
                    self?.launchAtLoginErrorMessage = errorMessage
                    self?.showLaunchAtLoginError = true
                }
            }
            .store(in: &cancellables)
    }
    
    private func loadAvailableFonts() {
        availableFonts = FontManager.availableMonospacedFonts()
    }
    
    func addFallbackFont() {
        let usedFonts = Set([FontManager.shared.editorSettings.primaryFontName] + 
                           FontManager.shared.editorSettings.fallbackFontNames)
        selectedFallbackFont = availableFonts.first { !usedFonts.contains($0) } ?? ""
        if !selectedFallbackFont.isEmpty {
            showingAddFallbackSheet = true
        }
    }
    
    func removeFallbackFont(at index: Int) {
        FontManager.shared.editorSettings.fallbackFontNames.remove(at: index)
    }

    enum Tab: String, CaseIterable, Hashable {
        case clipboard, paste, capture, comparison, desktopNotes, editor, ai, general, fonts, permission, about

        static let features: [Self] = [.clipboard, .paste, .capture, .comparison, .desktopNotes, .editor, .ai]
        static let environment: [Self] = [.general, .fonts, .permission, .about]

        var titleKey: String {
            switch self {
            case .clipboard: "Copy History"
            case .paste: "Pasting"
            case .capture: "Screen Text Capture"
            case .comparison: "Text Comparison"
            case .desktopNotes: "Desktop Notes"
            case .editor: "Live Editor"
            case .ai: "AI Integration"
            case .general: "General"
            case .fonts: "Fonts"
            case .permission: "Permissions"
            case .about: "About Kipple"
            }
        }

        var symbolName: String {
            switch self {
            case .clipboard: "clock.arrow.circlepath"
            case .paste: "document.on.clipboard"
            case .capture: "text.viewfinder"
            case .comparison: "rectangle.split.2x1"
            case .desktopNotes: "note.text"
            case .editor: "square.and.pencil"
            case .ai: "sparkles"
            case .general: "gearshape"
            case .fonts: "textformat"
            case .permission: "lock.shield"
            case .about: "info.circle"
            }
        }

        var introduction: LocalizedStringKey? {
            switch self {
            case .clipboard: "settings.history.intro"
            case .paste: "settings.paste.intro"
            case .capture: "settings.capture.intro"
            case .comparison: "settings.compare.intro"
            case .desktopNotes: "settings.notes.intro"
            case .editor: "settings.editor.intro"
            case .ai: "settings.ai.intro"
            case .general, .fonts, .permission, .about: nil
            }
        }
    }
}
