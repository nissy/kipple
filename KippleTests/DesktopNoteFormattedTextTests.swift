import AppKit
import XCTest
@testable import Kipple

@MainActor
final class DesktopNoteFormattedTextTests: XCTestCase {
    private let font = NSFont.systemFont(ofSize: 13)
    private let screen = NSRect(x: 0, y: 0, width: 900, height: 700)

    func testDisplayMenuListsAllFormatsAndDisablesMissingClipboardData() async throws {
        var item = ClipItem(content: "Styled note")
        let note = DesktopNotePanel(item: item, screenFrame: screen)
        defer { note.close() }
        XCTAssertEqual(note.makeDisplayModeMenu().items.map(\.title), [
            AppSettings.shared.localizedString("Plain Text"), "Markdown", "HTML", "RTF", "RTFD"
        ])
        XCTAssertEqual(note.makeDisplayModeMenu().items.map(\.isEnabled), [true, true, false, false, false])
        XCTAssertEqual(note.makeDisplayModeMenu().items.map(\.state), [.on, .off, .off, .off, .off])
        XCTAssertEqual(note.noteContentController.hostingController.rootView.displayedFormat, "Plain text")
        XCTAssertEqual(note.displayModeButton?.title, "Plain text")

        item.richText = try richText(for: item.content, type: .rtf, data: rtf(item.content))
        note.update(from: item)
        XCTAssertEqual(note.makeDisplayModeMenu().items.map(\.isEnabled), [true, true, false, true, false])
        XCTAssertEqual(note.displayModeButton?.title, "Plain text")
        try selectDesktopNoteDisplayMode(.richText([.rtf]), in: note)
        let view = try await displayedRichText(in: note, format: "RTF")
        XCTAssertEqual(view.string, item.content)
        let displayedFont = try XCTUnwrap(view.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(displayedFont.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertTrue(view.isSelectable)
        XCTAssertFalse(view.isEditable)
        XCTAssertEqual(note.makeDisplayModeMenu().items.map(\.state), [.off, .off, .off, .on, .off])
        XCTAssertEqual(note.noteContentController.hostingController.rootView.displayedFormat, "RTF")
        XCTAssertEqual(note.displayModeButton?.title, "RTF")

        item.richText = nil
        note.update(from: item)
        XCTAssertEqual(note.displayMode, .richText([.rtf]))
        XCTAssertEqual(note.noteContentController.hostingController.rootView.displayedFormat, "Plain text")
        XCTAssertEqual(note.displayModeButton?.title, "Plain text")
        XCTAssertEqual(note.makeDisplayModeMenu().items.map(\.isEnabled), [true, true, false, false, false])
    }

    func testCanSwitchBetweenAllAvailableFormatsOfTheSameClipboardItem() async throws {
        let text = "**Note**"
        let attributed = NSAttributedString(string: text, attributes: [.font: font])
        let rtfd = try XCTUnwrap(attributed.rtfd(
            from: NSRange(location: 0, length: attributed.length), documentAttributes: [:]
        ))
        let source = try richText(for: text, representations: [
            .rtfd: rtfd, .rtf: rtf(text), .html: Data("<em>HTML Note</em>".utf8)
        ])
        let note = DesktopNotePanel(item: ClipItem(content: text, richText: source), screenFrame: screen)
        defer { note.close() }
        _ = try await displayedRichText(in: note, format: "RTFD")
        XCTAssertEqual(note.displayMode, .richText([.rtfd]))
        XCTAssertEqual(note.makeDisplayModeMenu().items.map(\.isEnabled), Array(repeating: true, count: 5))

        try selectDesktopNoteDisplayMode(.richText([.rtf]), in: note)
        _ = try await displayedRichText(in: note, format: "RTF")
        try selectDesktopNoteDisplayMode(.richText([.html]), in: note)
        let html = try await waitForDesktopNoteWebView(in: note, format: "HTML")
        let original = try await html.evaluateJavaScript("document.querySelector('em').innerText") as? String
        XCTAssertEqual(original, "HTML Note")
        try selectDesktopNoteDisplayMode(.markdown, in: note)
        let markdown = try await waitForDesktopNoteWebView(in: note)
        let rendered = try await markdown.evaluateJavaScript("document.querySelector('strong').innerText") as? String
        XCTAssertEqual(rendered, "Note")
        try selectDesktopNoteDisplayMode(.plainText, in: note)
        XCTAssertEqual(note.displayModeButton?.title, "Plain text")
        XCTAssertEqual(note.makeDisplayModeMenu().items.map(\.state), [.on, .off, .off, .off, .off])
    }

    func testInitialDisplayStaysSelectedAndMarkdownCanBeForcedForPlainText() async throws {
        var item = ClipItem(content: "Unformatted note")
        let note = DesktopNotePanel(item: item, screenFrame: screen)
        defer { note.close() }
        item = item.replacingContent(with: "# Heading")
        note.update(from: item)
        XCTAssertEqual(note.displayModeButton?.title, "Plain text")
        XCTAssertEqual(note.displayMode, .plainText)

        try selectDesktopNoteDisplayMode(.markdown, in: note)
        item = item.replacingContent(with: "1. Ordinary numbered line")
        note.update(from: item)
        let markdown = try await waitForDesktopNoteWebView(in: note)
        let text = try await markdown.evaluateJavaScript("document.querySelector('ol li').innerText") as? String
        XCTAssertEqual(text, "Ordinary numbered line")
        XCTAssertEqual(note.displayMode, .markdown)
    }

    func testCompactNoteShowsTheWholeFormatNameInItsDisplayButton() throws {
        let save: (String?, String?, Bool) async throws -> Void = { _, _, _ in }
        let note = DesktopNotePanel(item: ClipItem(content: "Short"), screenFrame: screen, onSave: save)
        defer { note.close() }
        note.setContentSize(note.minSize)
        note.orderFrontRegardless()
        let content = try XCTUnwrap(note.contentView)
        content.layoutSubtreeIfNeeded()
        let button = try XCTUnwrap(note.displayModeButton)
        let close = try XCTUnwrap(note.closeButton)

        XCTAssertEqual(button.title, "Plain text")
        XCTAssertEqual(button.imagePosition, .imageLeading)
        XCTAssertGreaterThanOrEqual(button.frame.width + 0.5, button.intrinsicContentSize.width)
        XCTAssertLessThan(button.convert(button.bounds, to: content).maxX, close.convert(close.bounds, to: content).minX)
    }

    func testRTFDScalesAFullWidthEmbeddedImageWhileKeepingTheOriginalAttachment() async throws {
        let image = NSImage(size: NSSize(width: 800, height: 120), flipped: false) { rect in
            NSColor.systemRed.setFill()
            rect.fill()
            return true
        }
        let wrapper = FileWrapper(regularFileWithContents: try XCTUnwrap(image.tiffRepresentation))
        wrapper.preferredFilename = "fixture.tiff"
        let attachment = NSTextAttachment(fileWrapper: wrapper)
        let text = NSMutableAttributedString(string: "Image ")
        text.append(NSAttributedString(attachment: attachment))
        let data = try XCTUnwrap(text.rtfd(from: NSRange(location: 0, length: text.length), documentAttributes: [:]))
        let source = try richText(for: text.string, type: .rtfd, data: data)
        let note = DesktopNotePanel(
            item: ClipItem(content: text.string, richText: source), screenFrame: screen, displayMode: nil
        )
        defer { note.close() }
        let view = try await displayedRichText(in: note, format: "RTFD")
        let rendered = try XCTUnwrap(view.textStorage)
        XCTAssertEqual(view.enclosingScrollView?.contentInsets.top, 0)
        XCTAssertEqual(rendered.string, text.string)
        let linkedImage = try XCTUnwrap(
            rendered.attribute(.attachment, at: text.length - 1, effectiveRange: nil) as? NSTextAttachment
        )
        let cell = try XCTUnwrap(linkedImage.attachmentCell as? NSTextAttachmentCell)
        XCTAssertEqual(cell.image?.size, image.size)
        XCTAssertEqual(linkedImage.fileWrapper?.regularFileContents, wrapper.regularFileContents)
        let layout = try XCTUnwrap(view.layoutManager)
        let container = try XCTUnwrap(view.textContainer)
        for width: CGFloat in [250, 385] {
            simulateDesktopNoteLiveResize(note, to: NSSize(width: width, height: 220))
            note.contentView?.layoutSubtreeIfNeeded()
            layout.ensureLayout(for: container)
            let glyph = layout.glyphIndexForCharacter(at: text.length - 1)
            let size = layout.attachmentSize(forGlyphAt: glyph)
            XCTAssertEqual(size.width, container.size.width, accuracy: 1)
            XCTAssertEqual(size.height, size.width * image.size.height / image.size.width, accuracy: 1)
        }
    }

    func testHTMLKeepsStylesheetsGridAndLinksWithoutLoadingExternalImages() async throws {
        let html = """
        <head><style>
        @import 'https://example.invalid/style.css';
        .accent { background: rgb(248, 204, 68); }
        .columns { display: grid; grid-template-columns: 50px 50px; }
        </style></head>
        <p style="color: rgb(210, 0, 0); background-image: url('https://example.invalid/bg.png')">
        <strong class="accent">Bold</strong> <a href="/guide?a=1&amp;b=2">日本語ガイド</a>
        <span style="display:none">Hidden text</span>
        <img src="https://example.invalid/image.png" alt="Image description">
        <script>document.write('Injected content');</script></p>
        <div class="columns"><div>A</div><div>B</div></div>
        """
        let plain = "Bold 日本語ガイド Image description"
        let source = try richText(for: plain, type: .html, data: Data(html.utf8))
        let metadata = ClipMetadata(sourceURI: "https://example.org/article")
        let note = DesktopNotePanel(
            item: ClipItem(content: plain, metadata: metadata, richText: source), screenFrame: screen, displayMode: nil
        )
        defer { note.close() }
        let available = try XCTUnwrap(NSScreen.main?.visibleFrame)
        note.setFrameTopLeftPoint(NSPoint(x: available.minX + 40, y: available.maxY - 40))
        let view = try await waitForDesktopNoteWebView(in: note, format: "HTML")
        for _ in 0..<50 where note.displayMode == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(note.displayMode, .richText([.html]))
        let rendered = try await view.evaluateJavaScript("document.body.innerText") as? String
        XCTAssertEqual(rendered?.contains("Image description"), true)
        XCTAssertEqual(rendered?.contains("Hidden text"), false)
        XCTAssertEqual(rendered?.contains("Injected content"), false)
        let bold = try await view.evaluateJavaScript("getComputedStyle(document.querySelector('strong')).fontWeight") as? String
        let color = try await view.evaluateJavaScript("getComputedStyle(document.querySelector('strong')).backgroundColor")
        XCTAssertEqual(bold, "700")
        XCTAssertEqual(color as? String, "rgb(248, 204, 68)")
        let columns = try await view.evaluateJavaScript("getComputedStyle(document.querySelector('.columns')).display")
        XCTAssertEqual(columns as? String, "grid")
        let links = view.links.map { $0.1.absoluteString }
        XCTAssertEqual(links, ["https://example.org/guide?a=1&b=2"])
        let resources = try await view.evaluateJavaScript("performance.getEntriesByType('resource').map(r => r.name)")
        XCTAssertEqual(resources as? [String], [])
        let fits = "document.querySelector('.columns').getBoundingClientRect().bottom <= innerHeight"
        for _ in 0..<50 {
            if try await view.evaluateJavaScript(fits) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let fitsWithoutScrolling = try await view.evaluateJavaScript(fits) as? Bool
        let dimensions = try await view.evaluateJavaScript("[document.body.getBoundingClientRect().top, innerHeight]")
        XCTAssertEqual(fitsWithoutScrolling, true, "HTML body top and viewport: \(String(describing: dimensions))")
    }

    func testMarkdownRendersTaskListsTablesAndCodeFromTheParsedDocument() async throws {
        let source = """
        # **Work** [Guide](https://example.org/help)

        1. [x] 完了
        2. [ ] 確認

        | Item | State |
        | - | - |
        | Review | Ready |

        ```html
        <strong>literal code</strong>
        ```
        """
        let note = DesktopNotePanel(item: ClipItem(content: source), screenFrame: screen, displayMode: nil)
        defer { note.close() }
        let view = try await waitForDesktopNoteWebView(in: note, format: "Markdown")
        let taskStates = try await view.evaluateJavaScript("Array.from(document.querySelectorAll('input'), e => e.checked)")
        XCTAssertEqual(taskStates as? [Bool], [true, false])
        let tables = try await view.evaluateJavaScript("document.querySelectorAll('.table-scroll table').length")
        XCTAssertEqual(tables as? Int, 1)
        let code = try await view.evaluateJavaScript("document.querySelector('pre code').innerText")
        XCTAssertEqual(code as? String, "<strong>literal code</strong>\n")
        let heading = try await view.evaluateJavaScript("document.querySelector('h1 a').innerText")
        XCTAssertEqual(heading as? String, "Guide")
    }

    func testSelectionRenderedByWebKitCanBeCopied() async throws {
        let note = DesktopNotePanel(
            item: ClipItem(content: "**Copy this selection**"), screenFrame: screen, displayMode: nil
        )
        defer { note.close() }
        note.makeKeyAndOrderFront(nil)
        let view = try await waitForDesktopNoteWebView(in: note)
        let row = try XCTUnwrap(view.textRegions.lines.first)
        let start = view.textRegions.convert(NSPoint(x: row.minX + 1, y: row.midY), to: nil)
        let end = view.textRegions.convert(NSPoint(x: row.midX, y: row.midY), to: nil)
        try sendDesktopNoteMouseGesture(to: note, at: start, draggingTo: end)
        for _ in 0..<50 where view.selectedText.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(view.selectedText.isEmpty)

        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        XCTAssertTrue(view.copyPageSelection(to: clipboard))
        XCTAssertEqual(clipboard.string(forType: .string), view.selectedText)
    }

    func testInvalidStoredFormattingFallsBackToTheSuitableTextFormat() async throws {
        for (text, format) in [("# Fallback", "Markdown"), ("Fallback", "Plain text")] {
            let source = try richText(for: text, type: .rtf, data: Data([0, 255, 0]))
            let result = await DesktopNoteFormattedText.read(.init(source: source, baseURL: nil, font: font))
            XCTAssertNil(result)

            let item = ClipItem(content: text, richText: source)
            let note = DesktopNotePanel(item: item, screenFrame: screen, displayMode: nil)
            defer { note.close() }
            await Task.yield()
            XCTAssertEqual(note.displayModeButton?.title, format)
        }
    }

    func testHTMLWithoutBodyTextKeepsThePlainClipboardTextVisible() async throws {
        let text = "**Visible clipboard text**"
        let emptyMarkup = "<head><title>Page title</title></head><p> &nbsp; </p>"
        let source = try richText(for: text, type: .html, data: Data(emptyMarkup.utf8))
        let note = DesktopNotePanel(
            item: ClipItem(content: text, richText: source), screenFrame: screen, displayMode: nil
        )
        defer { note.close() }
        note.orderFrontRegardless()
        let result = await DesktopNoteFormattedText.read(.init(source: source, baseURL: nil, font: font))
        XCTAssertNil(result)
        XCTAssertEqual(note.displayModeButton?.title, "Markdown")
    }

    func testHTMLHiddenByAStylesheetFallsBackToTheVisibleClipboardText() async throws {
        let text = "**Visible clipboard text**"
        let markup = "<style>.hidden { display: none; }</style><p class=\"hidden\">Hidden content</p>"
        let source = try richText(for: text, type: .html, data: Data(markup.utf8))
        let note = DesktopNotePanel(
            item: ClipItem(content: text, richText: source), screenFrame: screen, displayMode: nil
        )
        defer { note.close() }
        note.orderFrontRegardless()
        for _ in 0..<150 where note.displayModeButton?.title != "HTML" {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(note.displayModeButton?.title, "HTML")
        let view = try await waitForDesktopNoteWebView(in: note, format: "Markdown")
        let visible = try await view.evaluateJavaScript("document.body.innerText") as? String
        XCTAssertEqual(visible, "Visible clipboard text")
        XCTAssertEqual(note.displayMode, .markdown)
    }

    func testFormattedDisplayRecognizesMarkdownWithoutTreatingOrdinaryTextAsMarkup() {
        let cases = [
            ("普通のメモ", "Plain text"), ("1. 連絡する", "Plain text"), ("https://example.org/", "Plain text"),
            ("参照: https://example.org/?q=](draft)", "Plain text"),
            ("\\[Literal](/help) https://example.org/", "Plain text"),
            ("[ https://example.org/", "Plain text"), ("\\[ https://example.org/]", "Plain text"),
            ("< https://example.org/>", "Plain text"), ("user@example.org", "Plain text"),
            ("\\*\\*Literal\\*\\*", "Plain text"), ("# 見出し", "Markdown"), ("**強調**", "Markdown"),
            ("- first", "Markdown"), ("- first\n- second", "Markdown"), ("1. first\n2. second", "Markdown"),
            ("1. [x] 完了", "Markdown"),
            ("[Guide](https://example.org/)", "Markdown"), ("日本語 [ガイド](/help)", "Markdown"),
            ("[Guide][ref]\n\n[ref]: /help", "Markdown"), ("<user@example.org>", "Markdown"),
            ("<https://example.org/>", "Markdown"), ("![Diagram](https://example.org/test.png)", "Markdown"),
            ("| Name | State |\n| - | - |\n| A | Ready |", "Markdown"), ("> Quote", "Markdown"),
            ("~~取り消し~~ と `コード`", "Markdown"), ("---", "Markdown"), ("```swift\nlet value = 1\n```", "Markdown")
        ]
        for (text, label) in cases {
            let content = DesktopNoteContent(item: ClipItem(content: text), displayMode: nil) { _ in }
            XCTAssertEqual(content.displayedFormat, label, text)
        }
    }

    func testRenderedRelativeMarkdownLinkFollowsTheCurrentSourceAndPlainOverride() async throws {
        var opened: [URL] = []
        let openLink: (URL) -> Void = { opened.append($0) }
        var item = ClipItem(content: "[Open the guide](/guide)", metadata: ClipMetadata(sourceURI: "https://example.org/page"))
        let note = DesktopNotePanel(item: item, screenFrame: screen, displayMode: nil, openLink: openLink)
        defer { note.close() }
        note.makeKeyAndOrderFront(nil)

        for host in ["example.org", "example.com"] {
            item.metadata?.sourceURI = "https://\(host)/page"
            note.update(from: item)
            note.contentView?.layoutSubtreeIfNeeded()
            let view = try await waitForDesktopNoteWebView(in: note, format: "Markdown")
            let region = try XCTUnwrap(view.links.first)
            let link = view.textRegions.convert(NSPoint(x: region.0.midX, y: region.0.midY), to: nil)
            try sendDesktopNoteMouseGesture(to: note, at: link)
            XCTAssertEqual(note.displayModeButton?.title, "Markdown")
            XCTAssertEqual(opened.last?.absoluteString, "https://\(host)/guide")
        }

        try selectDesktopNoteDisplayMode(.plainText, in: note)
        note.contentView?.layoutSubtreeIfNeeded()
        try sendDesktopNoteMouseGesture(to: note, at: try desktopNoteBodyPoint(in: note, x: 29))
        XCTAssertEqual(note.displayModeButton?.title, "Plain text")
        XCTAssertEqual(opened.count, 2)
    }

    func testRelativeMarkdownImageUsesTheRemoteImageControlOnlyInFormattedMode() {
        let text = "![Diagram](figure.png)"
        let metadata = ClipMetadata(sourceURI: "https://example.org/page")
        let item = ClipItem(content: text, metadata: metadata)
        let mode = DesktopNoteContent(item: item, displayMode: nil) { _ in }
        XCTAssertEqual(mode.displayedFormat, "Markdown")
        XCTAssertTrue(mode.offersRemoteImages)
        let plain = DesktopNoteContent(item: item, displayMode: .plainText) { _ in }
        XCTAssertEqual(plain.displayedFormat, "Plain text")
        XCTAssertFalse(plain.offersRemoteImages)
    }

    func testFormattedDisplayPrefersTheOriginalFormatAndAllowsPlainTextOverride() async throws {
        let text = "**Literal markers with original formatting**"
        let formatted = try richText(for: text, type: .rtf, data: rtf(text))
        let item = ClipItem(content: text, richText: formatted)
        let note = DesktopNotePanel(item: item, screenFrame: screen, displayMode: nil)
        defer { note.close() }
        for _ in 0..<40 where note.noteContentController.hostingController.rootView.displayedFormat != "RTF" {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(note.noteContentController.hostingController.rootView.displayedFormat, "RTF")
        XCTAssertEqual(note.displayModeButton?.title, "RTF")
        try selectDesktopNoteDisplayMode(.plainText, in: note)
        XCTAssertEqual(note.noteContentController.hostingController.rootView.displayedFormat, "Plain text")
        XCTAssertEqual(note.displayModeButton?.title, "Plain text")
    }

    func testMixedClipboardItemsKeepTheirOrderAndLabelOnlyTheDecodedFormats() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let first = NSPasteboardItem()
        first.setString("RTF first", forType: .string)
        first.setData(try rtf("RTF first"), forType: .rtf)
        first.setData(Data([0, 255, 0]), forType: .rtfd)
        let second = NSPasteboardItem()
        second.setString("Plain second", forType: .string)
        let third = NSPasteboardItem()
        third.setString("HTML third", forType: .string)
        third.setData(Data([0, 255, 0]), forType: .rtf)
        third.setData(Data("<em>HTML third</em>".utf8), forType: .html)
        XCTAssertTrue(pasteboard.writeObjects([first, second, third]))
        let text = try XCTUnwrap(pasteboard.string(forType: .string))
        let source = try XCTUnwrap(ClipboardRichText(pasteboard: pasteboard, text: text))
        let note = DesktopNotePanel(
            item: ClipItem(content: text, richText: source), screenFrame: screen, displayMode: nil
        )
        defer { note.close() }
        let web = try await waitForDesktopNoteWebView(in: note, format: "RTF · HTML")
        let native = try XCTUnwrap(note.contentView.flatMap(richView(in:)))
        XCTAssertEqual(native.string, "RTF first\nPlain second")
        let displayedHTML = try await web.evaluateJavaScript("document.body.innerText") as? String
        XCTAssertEqual(displayedHTML?.trimmingCharacters(in: .whitespacesAndNewlines), "HTML third")
        XCTAssertGreaterThan(native.convert(native.bounds, to: nil).midY, web.convert(web.bounds, to: nil).midY)
    }

    func testCancelledHTMLReadCannotChangeTheUserSelectedPlainTextMode() async throws {
        let text = "**Markers**"
        let html = try richText(for: text, type: .html, data: Data("<strong>Markers</strong>".utf8))
        let item = ClipItem(content: text, richText: html)
        let note = DesktopNotePanel(item: item, screenFrame: screen, displayMode: nil)
        defer { note.close() }
        await Task.yield()
        try selectDesktopNoteDisplayMode(.plainText, in: note)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(note.noteContentController.hostingController.rootView.displayedFormat, "Plain text")
        XCTAssertEqual(note.displayModeButton?.title, "Plain text")
    }
}

extension DesktopNoteFormattedTextTests {
    func testHTMLInheritsHistoryFontForPropertiesNotSpecifiedInTheSource() async throws {
        let text = "History family and size. Source family. Source size."
        let html = """
        <style>#custom-family { font-family: Helvetica, sans-serif; }</style>
        <p id="default">History family and size.</p>
        <p id="custom-family">Source family.</p>
        <p id="custom-size" style="font-size: 15px">Source size.</p>
        """
        let source = try richText(for: text, type: .html, data: Data(html.utf8))
        let note = DesktopNotePanel(item: ClipItem(content: text, richText: source), screenFrame: screen)
        defer { note.close() }
        let view = try await waitForDesktopNoteWebView(in: note, format: "HTML")
        let familyResult = try await view.evaluateJavaScript("""
        ['default', 'custom-family', 'custom-size'].map(id =>
          getComputedStyle(document.getElementById(id)).fontFamily.split(',')[0].replace(/['"]/g, '').trim())
        """)
        let sizeResult = try await view.evaluateJavaScript("""
        ['default', 'custom-family', 'custom-size'].map(id =>
          parseFloat(getComputedStyle(document.getElementById(id)).fontSize))
        """)
        let font = note.noteContentController.hostingController.rootView.historyFont
        let family = font.familyName ?? "-apple-system"
        XCTAssertEqual(familyResult as? [String], [family, "Helvetica", family])
        let defaultSize = Double(min(font.pointSize, 16))
        XCTAssertEqual(sizeResult as? [Double], [defaultSize, defaultSize, 15])
    }

    func rtf(_ text: String) throws -> Data {
        let value = NSAttributedString(string: text, attributes: [.font: NSFont.boldSystemFont(ofSize: 15)])
        return try XCTUnwrap(value.rtf(from: NSRange(location: 0, length: value.length), documentAttributes: [:]))
    }

    func richText(for text: String, type: NSPasteboard.PasteboardType, data: Data) throws -> ClipboardRichText {
        try richText(for: text, representations: [type: data])
    }

    func richText(for text: String, representations: [NSPasteboard.PasteboardType: Data]) throws -> ClipboardRichText {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        for (type, data) in representations { item.setData(data, forType: type) }
        XCTAssertTrue(pasteboard.writeObjects([item]))
        return try XCTUnwrap(ClipboardRichText(pasteboard: pasteboard, text: text))
    }

    func richView(in view: NSView) -> NSTextView? {
        if let view = view as? NSTextView, view.isRichText { return view }
        return view.subviews.lazy.compactMap(richView(in:)).first
    }

    func displayedRichText(in note: DesktopNotePanel, format: String) async throws -> NSTextView {
        note.orderFrontRegardless()
        for _ in 0..<100 {
            note.contentView?.layoutSubtreeIfNeeded()
            if note.displayModeButton?.title == format, let view = note.contentView.flatMap(richView(in:)) {
                return view
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("The note did not display \(format).")
        return try XCTUnwrap(note.contentView.flatMap(richView(in:)))
    }
}

@MainActor
func selectDesktopNoteDisplayMode(_ mode: DesktopNoteDisplayMode, in note: DesktopNotePanel) throws {
    let menu = note.makeDisplayModeMenu()
    let index = try XCTUnwrap(menu.items.firstIndex { $0.representedObject as? DesktopNoteDisplayMode == mode })
    XCTAssertTrue(menu.items[index].isEnabled)
    menu.performActionForItem(at: index)
}

@MainActor
func waitForDesktopNoteWebView(in note: DesktopNotePanel, format: String = "Markdown") async throws -> DesktopNoteWebView {
    note.orderFrontRegardless()
    for _ in 0..<150 {
        note.contentView?.layoutSubtreeIfNeeded()
        if note.displayModeButton?.title == format,
           let view = note.noteContentController.webViews.first(where: { !$0.textRegions.lines.isEmpty }) {
            return view
        }
        try await Task.sleep(for: .milliseconds(20))
    }
    XCTFail("The note did not render \(format).")
    return try XCTUnwrap(note.noteContentController.webViews.first)
}
