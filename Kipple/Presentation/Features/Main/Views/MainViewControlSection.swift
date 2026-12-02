//
//  MainViewControlSection.swift
//  Kipple
//
//  Created by Kipple on 2025/06/30.
//

import SwiftUI
import AppKit

struct MainViewControlSection: View {
    @Binding var editorMode: MainViewModel.ClipboardEditorMode
    let isEditorLocked: Bool
    let canSave: Bool
    let onSave: () -> Void
    let onTrim: () -> Void
    let onFormat: (ClipboardTextFormat) -> Void
    @ObservedObject private var appSettings = AppSettings.shared

    private let iconFont = Font.system(size: 11, weight: .semibold)

    var body: some View {
        HStack(spacing: 6) {
            controlButtons
            Spacer()
        }
        .padding(.horizontal, MainViewMetrics.contentHorizontalInset)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    private var controlButtons: some View {
        HStack(spacing: MainViewMetrics.toolbarItemSpacing) {
            editModeButton
            saveButton
            formatMenu
        }
    }

    private var editModeButton: some View {
        Button(action: toggleEditorMode) {
            HStack(spacing: 4) {
                Text(editModeButtonTitle)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                if !editModeShortcut.isEmpty {
                    shortcutBadge(editModeShortcut)
                }
            }
                .padding(.horizontal, KippleButtonMetrics.editorControlHorizontalPadding)
                .frame(
                    minWidth: KippleButtonMetrics.editorModeMinWidth,
                    minHeight: KippleButtonMetrics.editorControlHeight
                )
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(editModeButtonTitle))
        .buttonStyle(PlainButtonStyle())
        .foregroundStyle(isEditing || isEditorLocked ? Color.primary : .white)
        .background {
            if isEditing || isEditorLocked {
                Color(nsColor: .controlBackgroundColor)
            } else {
                primaryButtonBackground
            }
        }
        .clipShape(editorControlShape)
        .overlay(editorControlShape.strokeBorder(Color(nsColor: .separatorColor)))
        .disabled(isEditorLocked)
        .help(Text(editModeButtonHelpText))
        .focusable(false)
        .focusEffectDisabled()
    }

    private var formatMenu: some View {
        HStack(spacing: 0) {
            Button(action: trim) {
                Image(systemName: "scissors")
                    .font(iconFont)
                    .frame(
                        width: KippleButtonMetrics.editorTrimButtonWidth,
                        height: KippleButtonMetrics.editorControlHeight
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel(Text("editor.trim"))

            Rectangle()
                .fill(formatButtonSeparatorColor)
                .frame(width: 1, height: KippleButtonMetrics.editorControlHeight - 12)
                .padding(.vertical, 6)
                .allowsHitTesting(false)

            Menu {
                Button(action: { format(.json) }, label: {
                    Label {
                        Text("editor.format.json")
                    } icon: {
                        Image(systemName: "curlybraces")
                    }
                })

                Button(action: { format(.yaml) }, label: {
                    Label {
                        Text("editor.format.yaml")
                    } icon: {
                        Image(systemName: "list.bullet.rectangle")
                    }
                })
            } label: {
                Image(systemName: "chevron.down")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(formatButtonForegroundColor)
                    .font(iconFont)
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .frame(
                width: KippleButtonMetrics.editorFormatMenuButtonWidth,
                height: KippleButtonMetrics.editorControlHeight
            )
            .contentShape(Rectangle())
            .accessibilityLabel(Text("editor.format"))
        }
        .foregroundColor(formatButtonForegroundColor)
        .background(formatButtonBackground)
        .clipShape(editorControlShape)
        .overlay(editorControlShape.stroke(formatButtonBorderColor, lineWidth: 1))
        .shadow(color: formatButtonShadowColor, radius: 4, y: 2)
        .disabled(isFormatDisabled)
        .contentShape(Rectangle())
        .help(Text(formatButtonHelpText))
        .focusable(false)
        .focusEffectDisabled()
    }

    private var saveButton: some View {
        Button(action: save) {
            saveButtonLabel
                .padding(.horizontal, KippleButtonMetrics.editorControlHorizontalPadding)
                .frame(height: KippleButtonMetrics.editorControlHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .foregroundColor(saveButtonForegroundColor)
        .background(saveButtonBackground)
        .clipShape(editorControlShape)
        .overlay(editorControlShape.stroke(saveButtonBorderColor, lineWidth: 1))
        .shadow(color: saveButtonShadowColor, radius: 4, y: 2)
        .disabled(isSaveDisabled)
        .help(Text(saveButtonHelpText))
        .focusable(false)
        .focusEffectDisabled()
    }

    private var saveButtonLabel: some View {
        HStack(spacing: 4) {
            Text("editor.saveToHistory")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            let shortcut = getShortcutKeyDisplay()
            if !shortcut.isEmpty {
                shortcutBadge(shortcut)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("editor.saveToHistory"))
    }

    private func shortcutBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(.foreground.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
    }

    private var editorControlShape: RoundedRectangle {
        RoundedRectangle(
            cornerRadius: KippleButtonMetrics.editorControlCornerRadius,
            style: .continuous
        )
    }

    private var primaryButtonBackground: LinearGradient {
        LinearGradient(
            colors: [
                Color.accentColor,
                Color.accentColor.opacity(0.85)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var isEditing: Bool {
        editorMode == .editing
    }

    private var isFormatDisabled: Bool {
        isEditorLocked || !isEditing
    }

    private var isSaveDisabled: Bool {
        isEditorLocked || !canSave
    }

    private var editModeButtonTitle: LocalizedStringKey {
        if isEditorLocked {
            return "editor.mode.locked"
        }

        return isEditing ? "editor.mode.finishEditing" : "editor.mode.startEditing"
    }

    private var editModeButtonHelpText: LocalizedStringKey {
        if isEditorLocked { return "editor.locked.help" }
        return isEditing ? "editor.mode.finishEditing.help" : editModeButtonTitle
    }

    private var editModeShortcut: String {
        isEditing ? "ESC" : ""
    }

    private var disabledButtonBackground: LinearGradient {
        LinearGradient(
            colors: [
                Color.secondary.opacity(0.09),
                Color.secondary.opacity(0.055)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var saveButtonBackground: LinearGradient {
        isSaveDisabled ? disabledButtonBackground : primaryButtonBackground
    }

    private var saveButtonForegroundColor: Color {
        isSaveDisabled ? disabledEditorControlForeground : Color.white
    }

    private var saveButtonBorderColor: Color {
        isSaveDisabled ? disabledEditorControlBorder : Color.white.opacity(0.15)
    }

    private var saveButtonShadowColor: Color {
        isSaveDisabled ? Color.clear : Color.black.opacity(0.12)
    }

    private var saveButtonHelpText: LocalizedStringKey {
        if isEditorLocked {
            return "editor.locked.help"
        }

        if !canSave {
            return "editor.saveToHistory.noChanges"
        }

        return "editor.saveToHistory"
    }

    private var formatButtonBackground: LinearGradient {
        if isFormatDisabled {
            return disabledButtonBackground
        }

        return primaryButtonBackground
    }

    private var formatButtonForegroundColor: Color {
        isFormatDisabled ? disabledEditorControlForeground : Color.white
    }

    private var formatButtonBorderColor: Color {
        isFormatDisabled ? disabledEditorControlBorder : Color.white.opacity(0.15)
    }

    private var formatButtonSeparatorColor: Color {
        isFormatDisabled ? Color.secondary.opacity(0.10) : Color.white.opacity(0.25)
    }

    private var formatButtonShadowColor: Color {
        isFormatDisabled ? Color.clear : Color.black.opacity(0.12)
    }

    private var disabledEditorControlForeground: Color {
        .secondary
    }

    private var disabledEditorControlBorder: Color {
        Color.secondary.opacity(0.09)
    }

    private func toggleEditorMode() {
        guard !isEditorLocked else { return }
        editorMode = isEditing ? .display : .editing
    }

    private var formatButtonHelpText: LocalizedStringKey {
        if isEditorLocked {
            return "editor.locked.help"
        }

        if !isEditing {
            return "editor.editTools.requiresEditing"
        }

        return "editor.editTools.help"
    }

    private func trim() {
        guard !isFormatDisabled else { return }
        onTrim()
    }

    private func save() {
        guard !isSaveDisabled else { return }
        onSave()
    }

    private func format(_ textFormat: ClipboardTextFormat) {
        guard !isFormatDisabled else { return }
        onFormat(textFormat)
    }

    private func getShortcutKeyDisplay() -> String {
        appSettings.editorShortcut(.save).displayName
    }
}
