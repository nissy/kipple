//
//  MainViewEditorSection.swift
//  Kipple
//
//  Created by Kipple on 2025/06/30.
//

import SwiftUI

struct MainViewEditorSection: View {
    @Binding var editorText: String
    @Binding var isAlwaysOnTop: Bool
    let isEditing: Bool
    let isLocked: Bool
    let onToggleAlwaysOnTop: () -> Void
    let onBeginEditing: () -> Void
    let onCommitEditing: () -> Void
    let onClear: () -> Void
    var isClipboardUpdated = false
    @State private var scrollOffset: CGFloat = 0
    @ObservedObject private var fontManager = FontManager.shared
    @State private var hoveredClearButton = false
    private let clearButtonInset: CGFloat = 20
    private static let previewTextColor = NSColor(Color(nsColor: .labelColor).opacity(0.85))
    private var isTextEditable: Bool {
        isEditing && !isLocked
    }
    
    var body: some View {
        VStack(spacing: 0) {
            editorStatusLabel
            if isClipboardUpdated {
                Text("Clipboard updated. Your edits are preserved.").font(.caption).foregroundStyle(.secondary)
            }

            // エディタコンテンツ
            ZStack(alignment: .bottomTrailing) {
                SimpleLineNumberView(
                    text: $editorText,
                    font: fontManager.editorFont,
                    isEditable: isTextEditable,
                    onDoubleClick: isLocked ? {} : onBeginEditing,
                    onEscape: onCommitEditing,
                    textColor: isTextEditable ? .textColor : Self.previewTextColor
                ) { offset in
                    scrollOffset = offset
                }
                .padding(.trailing, isTextEditable ? clearButtonInset : 0)

                if isTextEditable {
                    clearEditorButton
                }
            }
            .background(
                RoundedRectangle(cornerRadius: KippleGlassMetrics.editorCornerRadius, style: .continuous)
                    .fill(editorFieldFillColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: KippleGlassMetrics.editorCornerRadius, style: .continuous)
                    .stroke(editorFieldStrokeColor, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: KippleGlassMetrics.editorCornerRadius, style: .continuous))
            .padding(.horizontal, MainViewMetrics.contentHorizontalInset)
            .padding(.top, 8)
            .padding(.bottom, 8)
        }
        .onReceive(NotificationCenter.default.publisher(for: .editorFontSettingsChanged)) { _ in
            // フォント設定が変更されたときにビューを更新
        }
    }

    private var editorStatusLabel: some View {
        HStack {
            Text(statusText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .accessibilityAddTraits(.isHeader)

            Spacer()
        }
        .padding(.horizontal, MainViewMetrics.contentHorizontalInset + 2)
        .padding(.top, 4)
        .padding(.bottom, 2)
    }

    private var statusText: LocalizedStringKey {
        if isLocked {
            return "editor.status.locked"
        }

        return isEditing ? "editor.status.editing" : "editor.status.livePreview"
    }

    private var editorFieldFillColor: Color {
        if isTextEditable {
            return Color(NSColor.textBackgroundColor).opacity(0.42)
        }

        return KippleGlassAppearance.readOnlyEditorFill
    }

    private var editorFieldStrokeColor: Color {
        if isTextEditable {
            return Color.accentColor.opacity(0.16)
        }

        return KippleGlassAppearance.readOnlyEditorStroke
    }

    private var clearEditorButton: some View {
        Button(action: onClear) {
            Image(systemName: "xmark.circle.fill")
                .font(MainViewMetrics.BottomBar.clearIconFont)
                .foregroundStyle(.secondary)
                .scaleEffect(hoveredClearButton ? 1.1 : 1.0)
        }
        .buttonStyle(PlainButtonStyle())
        .padding(.trailing, 8)
        .padding(.bottom, 6)
        .help(Text(clearHelpText))
        .onHover { hovering in
            hoveredClearButton = hovering
        }
    }

    private var clearHelpText: LocalizedStringKey {
        "Clear live editor"
    }
}
