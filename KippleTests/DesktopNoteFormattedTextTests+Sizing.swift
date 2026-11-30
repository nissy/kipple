import AppKit
import XCTest
@testable import Kipple

extension DesktopNoteFormattedTextTests {
    func testHTMLLimitsLargeTitlesAndPreservesSmallTextWhenResized() async throws {
        let text = "Video title · Channel name · Description · Views"
        let html = """
        <style>
          #title { font-size: 40px !important; font-weight: 700; }
          #responsive { font-size: 22px; }
          @media (max-width: 320px) { #responsive { font-size: 14px; } }
        </style>
        <h1 id="title"><span id="label">Video title</span> <small style="font-size:0.3em">Channel name</small></h1>
        <p id="description" style="font-size:11px">Description</p>
        <p id="responsive">Views</p>
        """
        let source = try richText(for: text, type: .html, data: Data(html.utf8))
        let note = try autosizingNote(for: ClipItem(content: text, richText: source), mode: .richText([.html]))
        defer { note.close() }
        simulateDesktopNoteLiveResize(note, to: NSSize(width: 450, height: 180))
        let web = try await waitForDesktopNoteWebView(in: note, format: "HTML")
        let styles = try await web.evaluateJavaScript("""
        [...document.querySelectorAll('#title, #label, small, #description, #responsive')].map(element => {
          const style = getComputedStyle(element);
          return [parseFloat(style.fontSize), Number(style.fontWeight)];
        })
        """)
        let resolvedStyles = try XCTUnwrap(styles as? [[Double]])
        XCTAssertEqual(resolvedStyles.map { $0[0] }, [16, 16, 12, 11, 16])
        XCTAssertEqual(resolvedStyles.first?[1], 700)

        simulateDesktopNoteLiveResize(note, to: NSSize(width: 280, height: 180))
        let respond = "parseFloat(getComputedStyle(document.querySelector('#responsive')).fontSize)"
        for _ in 0..<100 {
            let size = try await web.evaluateJavaScript(respond) as? Double
            if size == 14 { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("The HTML font did not return to its smaller size after resizing the note.")
    }

    func testAutomaticSizingFollowsTheRenderedFormatWhenSwitchingModes() async throws {
        let text = "**Format sizing**"
        let html = Data("<div style='width:360px;height:180px'>HTML sizing</div>".utf8)
        let rich = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 28)])
        let range = NSRange(location: 0, length: rich.length)
        let richData = try XCTUnwrap(rich.rtf(from: range, documentAttributes: [:]))
        let attachment = try makeImageAttachment(width: 315, height: 106)
        let withImage = NSAttributedString(attachment: attachment)
        let rtfd = try XCTUnwrap(withImage.rtfd(
            from: NSRange(location: 0, length: withImage.length), documentAttributes: [:]
        ))
        let source = try richText(for: text, representations: [.html: html, .rtf: richData, .rtfd: rtfd])
        let note = try autosizingNote(for: ClipItem(content: text, richText: source), mode: .plainText)
        defer { note.close() }
        let compact = note.frame

        try selectDesktopNoteDisplayMode(.richText([.html]), in: note)
        let web = try await waitForDesktopNoteWebView(in: note, format: "HTML")
        try await waitForNoteSize(note) { $0.width >= 400 && $0.height >= 220 }
        let htmlFrame = note.frame
        let visible = try await web.evaluateJavaScript("""
        (() => { const card = document.querySelector('div').getBoundingClientRect();
        return card.right <= innerWidth && card.bottom <= innerHeight; })()
        """)
        XCTAssertEqual(visible as? Bool, true)

        try selectDesktopNoteDisplayMode(.richText([.rtf]), in: note)
        _ = try await displayedRichText(in: note, format: "RTF")
        try await waitForNoteSize(note) { $0.width > compact.width && $0.width < htmlFrame.width && $0.height < 130 }

        try selectDesktopNoteDisplayMode(.richText([.rtfd]), in: note)
        _ = try await displayedRichText(in: note, format: "RTFD")
        try await waitForNoteSize(note) { $0.width >= 355 && $0.height >= 150 }

        try selectDesktopNoteDisplayMode(.markdown, in: note)
        _ = try await waitForDesktopNoteWebView(in: note)
        try await waitForNoteSize(note) { $0.width < 250 && $0.height < 125 }

        try selectDesktopNoteDisplayMode(.plainText, in: note)
        XCTAssertEqual(note.frame.width, compact.width)
        XCTAssertEqual(note.frame.height, compact.height)
        XCTAssertEqual(note.frame.minX, compact.minX)
        XCTAssertEqual(note.frame.maxY, compact.maxY)
    }

    func testMarkdownImageWidensTheNoteUpToTheAutomaticLimit() async throws {
        let attachment = try makeImageAttachment(width: 500, height: 90)
        let data = try XCTUnwrap(attachment.fileWrapper?.regularFileContents)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let item = ClipItem(content: "![Chart](data:image/png;base64,\(png.base64EncodedString()))")
        let note = try autosizingNote(for: item, mode: .markdown)
        defer { note.close() }
        let web = try await waitForDesktopNoteWebView(in: note)
        try await waitForNoteSize(note) { $0.width == DesktopNoteContent.maximumAutomaticWidth }
        let fits = try await web.evaluateJavaScript("""
        (() => { const img = document.querySelector('img');
        return img.naturalWidth > innerWidth && img.getBoundingClientRect().right <= innerWidth; })()
        """)
        XCTAssertEqual(fits as? Bool, true)
    }

    func testManualSizeIsKeptWhenADifferentFormatFinishesRendering() async throws {
        let text = "Manual size"
        let html = Data("<div style='width:360px;height:180px'>Wide format</div>".utf8)
        let source = try richText(for: text, type: .html, data: html)
        let note = try autosizingNote(for: ClipItem(content: text, richText: source), mode: .plainText)
        defer { note.close() }
        simulateDesktopNoteLiveResize(note, to: NSSize(width: 265, height: 135))
        let manual = note.frame
        try selectDesktopNoteDisplayMode(.richText([.html]), in: note)
        _ = try await waitForDesktopNoteWebView(in: note, format: "HTML")
        XCTAssertEqual(note.frame, manual)
        XCTAssertTrue(note.placement.usesManualSize)

        let blank = NSPoint(x: 235, y: 52)
        let menu = try XCTUnwrap(note.automaticSizeMenu(at: blank))
        menu.performActionForItem(at: 0)
        try await waitForNoteSize(note) { $0.width >= 400 && $0.height >= 220 }
        XCTAssertFalse(note.placement.usesManualSize)
        XCTAssertEqual(note.frame.maxY, manual.maxY)
    }

    func testMixedFormattingUsesTheWidestRenderedPartAndBothHeights() async throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let rtfItem = NSPasteboardItem()
        rtfItem.setString("Native line", forType: .string)
        rtfItem.setData(try rtf("Native line"), forType: .rtf)
        let htmlItem = NSPasteboardItem()
        htmlItem.setString("Web card", forType: .string)
        htmlItem.setString("<div style='width:315px;height:129px'>Web card</div>", forType: .html)
        XCTAssertTrue(pasteboard.writeObjects([rtfItem, htmlItem]))
        let text = try XCTUnwrap(pasteboard.string(forType: .string))
        let source = try XCTUnwrap(ClipboardRichText(pasteboard: pasteboard, text: text))
        let note = try autosizingNote(for: ClipItem(content: text, richText: source), mode: .richText([.rtf, .html]))
        defer { note.close() }
        let top = note.frame.maxY

        _ = try await waitForDesktopNoteWebView(in: note, format: "RTF · HTML")
        try await waitForNoteSize(note) { $0.width >= 355 && $0.height >= 200 }
        XCTAssertEqual(note.frame.maxY, top)
    }
}

private extension DesktopNoteFormattedTextTests {
    func autosizingNote(for item: ClipItem, mode: DesktopNoteDisplayMode) throws -> DesktopNotePanel {
        let area = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let note = DesktopNotePanel(item: item, screenFrame: area, displayMode: mode)
        note.setFrameTopLeftPoint(NSPoint(x: area.minX + 60, y: area.maxY - 45))
        note.orderFrontRegardless()
        return note
    }

    func waitForNoteSize(_ note: DesktopNotePanel, _ matches: (NSSize) -> Bool) async throws {
        for _ in 0..<100 {
            note.contentView?.layoutSubtreeIfNeeded()
            if matches(note.frame.size) { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Unexpected size for \(note.displayModeButton?.title ?? "note"): \(note.frame.size)")
    }

    func makeImageAttachment(width: CGFloat, height: CGFloat) throws -> NSTextAttachment {
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        let wrapper = FileWrapper(regularFileWithContents: try XCTUnwrap(image.tiffRepresentation))
        wrapper.preferredFilename = "autosizing.tiff"
        return NSTextAttachment(fileWrapper: wrapper)
    }
}
