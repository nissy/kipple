import AppKit
import XCTest
@testable import Kipple

extension DesktopNoteFormattedTextTests {
    func testLongHTMLWrapsDespiteCopiedClippingAndCanScrollToTheEnd() async throws {
        let paragraph = String(repeating: "折り返して全文を表示します。", count: 54)
        let source = """
        <body style="overflow:hidden">
        <div style="width:520px;height:30px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">
          <p id="unbroken">\(paragraph)</p>
        </div>
        <p id="clamped" style="display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:2;overflow:hidden">
          \(paragraph)<span id="clamp-end"> クランプの末尾</span>
        </p>
        <p id="last">本文の最終行</p>
        </body>
        """
        let rich = try richText(for: paragraph, type: .html, data: Data(source.utf8))
        let note = try compactReadingNote(for: ClipItem(content: paragraph, richText: rich), mode: .richText([.html]))
        defer { note.close() }
        let web = try await waitForDesktopNoteWebView(in: note, format: "HTML")

        let sizes = try await web.evaluateJavaScript("""
        (() => {
          const para = document.getElementById('unbroken');
          const clamp = document.getElementById('clamped');
          const range = document.createRange();
          range.selectNodeContents(para);
          return [range.getClientRects().length, para.parentElement.clientHeight >= para.offsetHeight,
                  document.getElementById('clamp-end').getBoundingClientRect().bottom <=
                    clamp.getBoundingClientRect().bottom, getComputedStyle(document.scrollingElement).overflowY,
                  document.documentElement.scrollWidth <= innerWidth + 1];
        })()
        """) as? [Any]
        let metrics = try XCTUnwrap(sizes)
        XCTAssertGreaterThan(metrics[0] as? Int ?? 0, 2)
        XCTAssertEqual(metrics[1] as? Bool, true)
        XCTAssertEqual(metrics[2] as? Bool, true)
        XCTAssertEqual(metrics[3] as? String, "auto")
        XCTAssertEqual(metrics[4] as? Bool, true)
        try await verifyWebEndIsReachable(in: web, selector: "#last", text: "本文の最終行")
    }

    func testLongMarkdownWrapsProseAndCodeAndCanScrollToTheEnd() async throws {
        let prose = String(repeating: "折り返しが必要な文章。", count: 80)
        let code = String(repeating: "longToken", count: 35)
        let source = """
        # Markdown

        \(prose)

        ```text
        \(code)
        ```

        <div id="raw-fragment">HTMLブロックの本文</div>

        Last line of the note.
        """
        let note = try compactReadingNote(for: ClipItem(content: source), mode: .markdown)
        defer { note.close() }
        let web = try await waitForDesktopNoteWebView(in: note)
        let result = try await web.evaluateJavaScript("""
        ['p', 'pre code'].map(selector => {
          const range = document.createRange();
          range.selectNodeContents(document.querySelector(selector));
          return range.getClientRects().length;
        })
        """)
        let lines = try XCTUnwrap(result as? [Int])
        XCTAssertTrue(lines.allSatisfy { $0 > 2 }, "Prose and code should both wrap. Lines: \(lines)")
        let displayed = try await web.evaluateJavaScript("document.querySelector('pre code').textContent") as? String
        XCTAssertEqual(displayed, code + "\n")
        let fragment = try await web.evaluateJavaScript("document.querySelectorAll('pre code')[1].textContent") as? String
        XCTAssertTrue(fragment?.contains("<div id=\"raw-fragment\">HTMLブロックの本文</div>") == true)
        try await verifyWebEndIsReachable(in: web, selector: "p:last-child", text: "Last line of the note.")
    }

    func testLongRichTextLetsReadersReachAndSelectTheWrappedFinalLine() async throws {
        let paragraph = String(repeating: "日本語の折り返しを確認します。", count: 215)
        let tail = "本文の最後の文字まで確認"
        let text = paragraph + "\n" + tail
        let rtfData = try rtf(text)
        let original = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 14)])
        let data = try XCTUnwrap(original.rtfd(
            from: NSRange(location: 0, length: original.length), documentAttributes: [:]
        ))
        let rich = try richText(for: text, representations: [.rtfd: data, .rtf: rtfData])
        for format in [DesktopNoteFormattedText.Format.rtf, .rtfd] {
            let note = try compactReadingNote(for: ClipItem(content: text, richText: rich), mode: .richText([format]))
            defer { note.close() }
            let view = try await displayedRichText(in: note, format: format.rawValue)
            let scroll = try XCTUnwrap(view.enclosingScrollView)
            let range = (view.string as NSString).range(of: tail)
            let layout = try XCTUnwrap(view.layoutManager)
            let container = try XCTUnwrap(view.textContainer)
            layout.ensureLayout(for: container)
            XCTAssertEqual(view.string, text)
            XCTAssertGreaterThan(layout.usedRect(for: container).height, 600)
            view.scrollRangeToVisible(range)
            XCTAssertGreaterThan(scroll.contentView.bounds.minY, 0)
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let bounds = layout.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
            XCTAssertTrue(view.visibleRect.insetBy(dx: -1, dy: -1).contains(bounds), "\(format.rawValue) end is visible")
        }
    }

    func testMixedPreviewCanScrollFromWrappedHTMLToTheFinalRTFParagraph() async throws {
        let paragraph = String(repeating: "折り返しのあるHTMLの本文。", count: 120)
        let tail = "混在している付箋の最終行"
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let html = NSPasteboardItem()
        html.setString(paragraph, forType: .string)
        html.setString("<p>\(paragraph)</p>", forType: .html)
        let rtfItem = NSPasteboardItem()
        rtfItem.setString(tail, forType: .string)
        rtfItem.setData(try rtf(tail), forType: .rtf)
        XCTAssertTrue(pasteboard.writeObjects([html, rtfItem]))
        let text = try XCTUnwrap(pasteboard.string(forType: .string))
        let source = try XCTUnwrap(ClipboardRichText(pasteboard: pasteboard, text: text))
        let note = try compactReadingNote(for: ClipItem(content: text, richText: source), mode: .richText([.html, .rtf]))
        defer { note.close() }
        let web = try await waitForDesktopNoteWebView(in: note, format: "RTF · HTML")
        let native = try await displayedRichText(in: note, format: "RTF · HTML")
        let scroll = try XCTUnwrap(web.enclosingScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        for _ in 0..<50 where scroll.contentView.documentRect.height < 400 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(native.string, tail)
        XCTAssertGreaterThan(scroll.contentView.documentRect.height, 400)
        let finalPart = native.convert(native.bounds, to: document)
        let viewport = scroll.contentView.convert(scroll.contentView.bounds, to: document)
        XCTAssertFalse(viewport.intersects(finalPart))
        XCTAssertTrue(document.scrollToVisible(finalPart))
        note.contentView?.layoutSubtreeIfNeeded()
        let scrolledViewport = scroll.contentView.convert(scroll.contentView.bounds, to: document)
        XCTAssertTrue(scrolledViewport.insetBy(dx: -1, dy: -1).contains(finalPart))
    }
}

private extension DesktopNoteFormattedTextTests {
    func compactReadingNote(for item: ClipItem, mode: DesktopNoteDisplayMode) throws -> DesktopNotePanel {
        let area = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let note = DesktopNotePanel(item: item, screenFrame: area, displayMode: mode)
        note.setFrameTopLeftPoint(NSPoint(x: area.minX + 60, y: area.maxY - 45))
        simulateDesktopNoteLiveResize(note, to: NSSize(width: 240, height: 145))
        note.orderFrontRegardless()
        return note
    }

    func verifyWebEndIsReachable(in view: DesktopNoteWebView, selector: String, text: String) async throws {
        _ = try await view.evaluateJavaScript("window.scrollTo(0, document.documentElement.scrollHeight)")
        let metrics = try await view.callAsyncJavaScript(
            """
            const tail = document.querySelector(selector);
            const rect = tail.getBoundingClientRect();
            const hit = document.elementFromPoint(rect.left + 2, rect.top + 2);
            return [tail.innerText.trim(), scrollY > 0, rect.bottom <= innerHeight + 1, tail.contains(hit)];
            """,
            arguments: ["selector": selector],
            in: nil,
            contentWorld: .page
        ) as? [Any]
        let result = try XCTUnwrap(metrics)
        XCTAssertEqual(result[0] as? String, text)
        XCTAssertEqual(result[1] as? Bool, true)
        XCTAssertEqual(result[2] as? Bool, true)
        XCTAssertEqual(result[3] as? Bool, true)
    }
}
