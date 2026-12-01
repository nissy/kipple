import AppKit
import Carbon.HIToolbox
import SwiftUI

struct DesktopNotePreviewLayout: Equatable {
    var width: CGFloat
    let height: CGFloat?
    var preferredWidth: CGFloat?

    func addingHorizontalInset(_ inset: CGFloat) -> Self {
        Self(width: width + inset, height: height, preferredWidth: preferredWidth.map { $0 + inset })
    }
}

struct DesktopNoteContent: View {
    static let controlsHeight: CGFloat = 32
    static let windowBorderInset: CGFloat = 6
    static let colorStripWidth: CGFloat = 7
    static let headerTopInset: CGFloat = 14
    static let automaticWidthCeiling: CGFloat = 960

    static func maximumAutomaticWidth(screenWidth: CGFloat, minimumWidth: CGFloat) -> CGFloat {
        min(screenWidth, max(minimumWidth, min(automaticWidthCeiling, floor(screenWidth / 4))))
    }

    let item: ClipItem
    let displayMode: DesktopNoteDisplayMode?
    let copyLink: (String) -> Void
    let historyFont = FontManager.shared.historyFont
    private let markdown: DesktopNoteMarkdown?
    private let longText: String?
    var formattedDocument: DesktopNoteFormattedText.Document?
    var showsBody = true
    var selectionRevision = 0
    var openURL: OpenURLAction?
    var measurementID = UUID()
    var onDocumentLayout: ((DesktopNotePreviewLayout, UUID) -> Void)?
    var onHTMLValidation: ((Int, Bool, UUID) -> Void)?

    init(item: ClipItem, displayMode: DesktopNoteDisplayMode?, copyLink: @escaping (String) -> Void) {
        self.item = item
        self.displayMode = displayMode
        self.copyLink = copyLink
        let forcingMarkdown = displayMode == .markdown
        markdown = displayMode == nil || forcingMarkdown
            ? DesktopNoteMarkdown(source: item.content, forced: forcingMarkdown)
            : nil
        let isLongPlainText = markdown == nil && item.content.utf16.count > DesktopNoteLongText.sizingCharacterLimit
        longText = isLongPlainText ? item.content : nil
    }

    private var sourceApp: String? { HistoryItemPreviewContent.visibleSourceApp(for: item) }
    private var windowTitle: String? { HistoryItemPreviewContent.visibleWindowTitle(for: item) }
    private var sourceURL: URL? { item.metadata?.sourceWebURL }
    private var hasSource: Bool { sourceApp != nil || windowTitle != nil || sourceURL != nil }
    private var hasTitle: Bool { showsBody && HistoryItemPreviewContent.nonempty(item.title) != nil }

    private var richText: ClipboardRichText? {
        guard let source = item.richText, source.text == item.content, !source.items.isEmpty else { return nil }
        return source
    }

    func supports(_ mode: DesktopNoteDisplayMode) -> Bool {
        guard let formats = mode.richFormats else { return true }
        guard let richText else { return false }
        return formats.allSatisfy { format in
            richText.items.contains { format.isAvailable(in: $0) }
        }
    }

    var combinedRichMode: DesktopNoteDisplayMode? {
        let formats = Set(richText?.items.compactMap { item in
            DesktopNoteFormattedText.Format.allCases.first { $0.isAvailable(in: item) }
        } ?? [])
        return formats.count > 1 ? .richText(formats) : nil
    }

    var formattingRequest: DesktopNoteFormattedText.Request? {
        guard let source = richText else { return nil }
        let formats = displayMode?.richFormats
            ?? (displayMode == nil ? Set(DesktopNoteFormattedText.Format.allCases) : [])
        guard !formats.isEmpty else { return nil }
        return .init(source: source, baseURL: sourceURL, font: historyFont, formats: formats)
    }

    var usesMarkdown: Bool { showsBody && formattedDocument == nil && markdown != nil }

    var fitsHTML: Bool {
        if let displayMode { return displayMode == .fitHTML }
        return formattedDocument?.formats == [.html]
    }

    var displayedMode: DesktopNoteDisplayMode {
        if showsBody, let formattedDocument { return fitsHTML ? .fitHTML : .richText(formattedDocument.formats) }
        return usesMarkdown ? .markdown : .plainText
    }

    var displayedFormat: String { displayedMode.label }

    func minimumHeight(at width: CGFloat) -> CGFloat {
        ceil(headerHeight(at: width)) + Self.controlsHeight + 40
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) {
                    if hasSource {
                        Divider().padding(.horizontal, HistoryItemPreviewContent.contentPadding).padding(.bottom, 8)
                    }
                }
            if showsBody {
                previewBody
            } else {
                Spacer(minLength: 0)
            }
            Divider().padding(.leading, Self.windowBorderInset + 1)
        }
        .padding(.bottom, Self.controlsHeight - 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.primary)
        .environment(\.locale, AppSettings.shared.appLocale)
        .transformEnvironment(\.openURL) { action in
            if let openURL { action = openURL }
        }
    }

    @ViewBuilder
    private var header: some View {
        if hasTitle || hasSource {
            VStack(alignment: .leading, spacing: 0) {
                if hasTitle {
                    HistoryItemPreviewTitle(title: item.title)
                        .textSelection(.enabled)
                        .id(selectionRevision)
                        .modifier(DesktopNoteTextRegions())
                        .frame(minHeight: 24, alignment: .topLeading)
                }
                if hasSource {
                    sourceSection
                        .id(selectionRevision)
                        .background(DesktopNoteSourceRegion().allowsHitTesting(false).accessibilityHidden(true))
                }
            }
            .padding(.horizontal, HistoryItemPreviewContent.contentPadding)
            .padding(.top, Self.headerTopInset)
            .padding(.bottom, hasSource ? 8 : 4)
        } else {
            Color.clear.frame(width: 0, height: Self.headerTopInset)
                .allowsHitTesting(false)
        }
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let sourceApp { sourceText(sourceApp, symbol: "square.grid.2x2", label: "Copied from") }
            if let windowTitle { sourceText(windowTitle, symbol: "macwindow", label: "Source window", maxLines: 2) }
            if let sourceURL { sourceLink(sourceURL) }
        }
        .font(.system(size: 12))
        .padding(.top, hasTitle ? 5 : 0)
        .padding(.bottom, 9)
    }

    private func sourceText(_ value: String, symbol: String, label: LocalizedStringKey, maxLines: Int = 1) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            sourceIcon(symbol)
            Text(verbatim: value)
                .lineLimit(maxLines)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .modifier(DesktopNoteTextRegions())
                .help(value)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(verbatim: value))
    }

    private func sourceLink(_ url: URL) -> some View {
        let address = url.absoluteString
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Link(destination: url) {
                sourceIcon("arrow.up.right.square")
            }
            .accessibilityLabel(Text("Source Link"))
            .accessibilityValue(Text(verbatim: address))
            Text(verbatim: HistorySourceLink.displayAddress(for: url))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .foregroundStyle(Color(nsColor: .linkColor))
                .textSelection(.enabled)
                .modifier(DesktopNoteTextRegions())
        }
        .background(DesktopNoteSourceRegion(isLink: true).allowsHitTesting(false).accessibilityHidden(true))
        .pointerStyle(.link)
        .help(address)
    }

    func headerHeight(at width: CGFloat) -> CGFloat {
        NSHostingController(rootView: header).sizeThatFits(in: NSSize(width: width, height: .infinity)).height
    }

    func fittedWidth(forBodyWidth bodyWidth: CGFloat, minimum: CGFloat, screenWidth: CGFloat) -> CGFloat {
        let maximum = Self.maximumAutomaticWidth(screenWidth: screenWidth, minimumWidth: minimum)
        let headerWidth = NSHostingController(rootView: header)
            .sizeThatFits(in: NSSize(width: maximum, height: .infinity)).width
        return min(maximum, max(minimum, ceil(max(headerWidth, bodyWidth))))
    }

    private func sourceIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .foregroundStyle(.secondary)
            .frame(width: 16)
            .accessibilityHidden(true)
    }

    // Markdown is laid out asynchronously, so start with its visible text before measuring the rendered view.
    func estimatedWindowSize(in screenFrame: NSRect, minimumWidth: CGFloat) -> NSSize {
        let maxWidth = Self.maximumAutomaticWidth(screenWidth: screenFrame.width, minimumWidth: minimumWidth)
        let text = String((longText ?? sizingText).prefix(DesktopNoteLongText.sizingCharacterLimit))
        let sizing = NSHostingController(rootView: VStack(alignment: .leading, spacing: 0) {
            header
            plainDocument(text)
                .padding(.horizontal, HistoryItemPreviewContent.contentPadding)
                .padding(.bottom, 8)
        })
        let ideal = sizing.sizeThatFits(in: NSSize(width: maxWidth, height: .infinity))
        let width = min(maxWidth, max(minimumWidth, ceil(ideal.width)))
        let wrapped = sizing.sizeThatFits(in: NSSize(width: width, height: .infinity))
        let height = min(screenFrame.height, ceil(wrapped.height) + Self.controlsHeight)
        return NSSize(width: width, height: height)
    }

    private var sizingText: String {
        usesMarkdown ? (markdown?.visibleText ?? item.content) : item.content
    }

    private func plainDocument(_ text: String) -> some View {
        Text(verbatim: text)
            .font(Font(historyFont))
            .lineLimit(nil)
            .lineSpacing(3)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var previewBody: some View {
        if let text = formattedDocument?.nativeText {
            DesktopNoteLongText(
                text: text.string,
                font: historyFont,
                attributedText: text,
                measurementID: measurementID
            ) {
                reportNativeLayout($0)
            }
            .id(selectionRevision)
            .padding(.trailing, Self.windowBorderInset)
        } else if let document = formattedDocument {
            if document.parts.count == 1, case .html(let markup, _) = document.parts[0].content {
                DesktopNoteWebPreview(
                    page: .init(markup: markup, baseURL: sourceURL, font: historyFont, fitsHTML: fitsHTML),
                    onLayout: reportWebLayout,
                    onHTMLValidation: { onHTMLValidation?(0, $0, measurementID) }, measurementID: measurementID
                )
                .padding(.leading, Self.colorStripWidth)
            } else {
                scrollingBody {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(document.parts.indices, id: \.self) { index in
                            DesktopNoteFormattedPart(
                                part: document.parts[index], font: historyFont, baseURL: sourceURL, fitsHTML: fitsHTML,
                                measurementID: measurementID, onPreferredWidth: reportPreferredWidth
                            ) {
                                onHTMLValidation?(index, $0, measurementID)
                            }
                        }
                    }
                }
            }
        } else if let markdown {
            DesktopNoteWebPreview(
                page: .init(markup: markdown.html, baseURL: sourceURL, font: historyFont, isMarkdown: true),
                onLayout: reportWebLayout, measurementID: measurementID
            )
            .padding(.leading, Self.colorStripWidth)
        } else if let longText {
            DesktopNoteLongText(text: longText, font: historyFont, measurementID: measurementID) {
                reportNativeLayout($0)
            }
            .id(selectionRevision)
            .padding(.trailing, Self.windowBorderInset)
        } else {
            scrollingBody {
                plainDocument(item.content).textSelection(.enabled)
                    .id(selectionRevision)
                    .modifier(DesktopNoteTextRegions(allowsSelectionMargin: true))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, HistoryItemPreviewContent.contentPadding)
                    .padding(.bottom, 8)
            }
        }
    }

    private func scrollingBody<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.vertical) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    Color.clear
                        .onGeometryChange(for: CGSize.self, of: \.size) {
                            onDocumentLayout?(DesktopNotePreviewLayout(width: $0.width, height: $0.height), measurementID)
                        }
                        .id(measurementID)
                }
        }
        .contentMargins(.trailing, Self.windowBorderInset, for: .scrollIndicators)
        .scrollIndicators(.visible)
    }

    private func reportNativeLayout(_ layout: DesktopNotePreviewLayout) {
        onDocumentLayout?(layout.addingHorizontalInset(Self.windowBorderInset), measurementID)
    }

    private func reportWebLayout(_ layout: DesktopNotePreviewLayout) {
        onDocumentLayout?(layout.addingHorizontalInset(Self.colorStripWidth), measurementID)
    }

    private func reportPreferredWidth(_ width: CGFloat) {
        onDocumentLayout?(DesktopNotePreviewLayout(width: 0, height: nil, preferredWidth: width), measurementID)
    }
}

private struct DesktopNoteFormattedPart: View {
    let part: DesktopNoteFormattedText.Part
    let font: NSFont
    let baseURL: URL?
    let fitsHTML: Bool
    let measurementID: UUID
    let onPreferredWidth: (CGFloat) -> Void
    let onHTMLValidation: (Bool) -> Void
    @State private var height: CGFloat = 22

    var body: some View {
        Group {
            switch part.content {
            case .native(let text):
                DesktopNoteLongText(text: text.string, font: font, attributedText: text, measurementID: measurementID) {
                    apply($0, inset: 0)
                }
            case .html(let markup, _):
                DesktopNoteWebPreview(
                    page: .init(markup: markup, baseURL: baseURL, font: font, fitsHTML: fitsHTML),
                    onLayout: { apply($0, inset: DesktopNoteContent.colorStripWidth) },
                    onHTMLValidation: onHTMLValidation, measurementID: measurementID
                )
                .padding(.leading, DesktopNoteContent.colorStripWidth)
            }
        }
        .frame(height: max(1, height))
    }

    private func apply(_ layout: DesktopNotePreviewLayout, inset: CGFloat) {
        if let measuredHeight = layout.height { height = ceil(measuredHeight) }
        if let preferredWidth = layout.preferredWidth { onPreferredWidth(preferredWidth + inset) }
    }
}

private struct DesktopNoteSourceRegion: NSViewRepresentable {
    var isLink = false

    func makeNSView(context: Context) -> RegionView {
        let view = RegionView()
        view.isLink = isLink
        return view
    }

    func updateNSView(_ view: RegionView, context: Context) {}

    final class RegionView: NSView {
        var isLink = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let note = window as? DesktopNotePanel else { return }
            if isLink {
                note.sourceLinkRegion = self
            } else {
                note.sourceRegion = self
            }
        }
    }
}

private struct DesktopNoteTextRegions: ViewModifier {
    var allowsSelectionMargin = false

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
            GeometryReader { geometry in
                RegionView(
                    lines: layouts.flatMap { anchored in
                        let origin = geometry[anchored.origin]
                        return anchored.layout.map { line in
                            line.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y)
                        }
                    },
                    allowsSelectionMargin: allowsSelectionMargin
                )
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private struct RegionView: NSViewRepresentable {
        let lines: [CGRect]
        let allowsSelectionMargin: Bool

        func makeNSView(context: Context) -> DesktopNoteTextHitView { DesktopNoteTextHitView() }

        func updateNSView(_ view: DesktopNoteTextHitView, context: Context) {
            view.lines = lines
            view.allowsSelectionMargin = allowsSelectionMargin
        }
    }
}

struct DesktopNoteCategoryMenu: View {
    var item: ClipItem
    var showsTitle = false
    let onChangeCategory: (ClipCategoryChange) async throws -> Void
    let onOpenCategoryManager: () -> Void
    @ObservedObject private var appSettings = AppSettings.shared

    var body: some View {
        HistoryCategoryMenu(
            itemID: item.id,
            categoryIDs: item.categoryIDs,
            isSelected: false,
            onChangeCategory: onChangeCategory,
            onOpenCategoryManager: onOpenCategoryManager,
            showsTitle: showsTitle
        )
        .environment(\.locale, appSettings.appLocale)
    }
}
