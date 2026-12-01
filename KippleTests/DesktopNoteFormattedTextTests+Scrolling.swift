import AppKit
import XCTest
@testable import Kipple

extension DesktopNoteFormattedTextTests {
    func testShortcutKeepsSeparatelyCopiedImageAndLinkInTheNote() async throws {
        let sample = NSImage(size: NSSize(width: 1, height: 1), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        let tiff = try XCTUnwrap(sample.tiffRepresentation)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try await verifyShortcutCopiesImageAndLink(png, as: .png)
        try await verifyShortcutCopiesImageAndLink(tiff, as: .tiff)
    }

    func testMarkdownPreviewBlocksExternalImages() async throws {
        let source = "# Report\n\n![Diagram](https://example.invalid/figure.png)"
        let note = try compactReadingNote(for: ClipItem(content: source), mode: .markdown)
        defer { note.close() }
        let web = try await waitForDesktopNoteWebView(in: note)
        let result = try await web.evaluateJavaScript("""
        (() => {
          const policy = document.querySelector('meta[http-equiv="Content-Security-Policy"]').content;
          const image = document.querySelector('img');
          const directives = policy.split(';').map(part => part.trim());
          return [directives.includes('img-src data:'), image.alt === 'Diagram', image.naturalWidth === 0];
        })()
        """) as? [Bool]
        XCTAssertEqual(result, [true, true, true])
    }

    func testFittedHTMLKeepsReadableContentAndCanSwitchBackToTheSourceLayout() async throws {
        let text = "Heading. First card. Second card. Picture. Table. Last paragraph."
        let image = NSImage(size: NSSize(width: 640, height: 160), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let wideCell = String(repeating: "Wide table cell ", count: 14)
        let html = """
        <style>
          #cards { display:grid; grid-template-columns: 450px 450px; }
          #first { color:#24123d; background:#f7df84; }
          #first a { color:inherit; }
          #emphasis { font-weight:700; font-style:italic; color:#771747; }
          #gradient { color:transparent; background:linear-gradient(red, blue); background-clip:text; }
          #hidden { display:none; }
        </style>
        <h1><span id="gradient">Heading</span></h1>
        <div id="cards" style="width:900px!important;height:28px;overflow:hidden">
          <div id="first"><span id="emphasis">First card.</span> <a href="https://example.org/page">Link</a></div>
          <div id="second" style="position:absolute;left:850px;color:#fff;background-color:#183153">Second card.</div>
          <div id="hidden">Hidden content</div>
        </div>
        <ul><li>List item</li></ul>
        <table><tr><td><img id="picture" src="data:image/png;base64,\(png.base64EncodedString())"
        width="640" height="160" alt="Picture"></td><td>\(wideCell)</td></tr></table>
        <p id="last">Last paragraph.</p>
        """
        let rich = try richText(for: text, type: .html, data: Data(html.utf8))
        let note = try compactReadingNote(for: ClipItem(content: text, richText: rich), mode: .richText([.html]))
        defer { note.close() }
        let gridStyle = "getComputedStyle(document.getElementById('cards')).display"
        let original = try await waitForDesktopNoteWebView(in: note, format: "HTML")
        let originalDisplay = try await original.evaluateJavaScript(gridStyle) as? String
        XCTAssertEqual(originalDisplay, "grid")

        try selectDesktopNoteDisplayMode(.fitHTML, in: note)
        let fitted = try await waitForDesktopNoteWebView(in: note, format: DesktopNoteDisplayMode.fitHTML.label)
        XCTAssertEqual(note.displayMode, .fitHTML)
        try await verifyFittedHTMLLayout(in: fitted)
        try await verifyFittedHTMLColors(in: fitted)
        try await verifyWebEndIsReachable(in: fitted, selector: "#last", text: "Last paragraph.")

        try selectDesktopNoteDisplayMode(.richText([.html]), in: note)
        let restored = try await waitForDesktopNoteWebView(in: note, format: "HTML")
        let restoredDisplay = try await restored.evaluateJavaScript(gridStyle) as? String
        XCTAssertEqual(restoredDisplay, "grid")
    }

    func testFittedHTMLPreservesTableColorsAndKeepsWideRowsScrollable() async throws {
        let longCell = String(repeating: "Wide column ", count: 16)
        let text = "Heading Coupon \(longCell) Total"
        let html = """
        <style>
          table { width: 940px; border-collapse: collapse; }
          thead { color: white; background: linear-gradient(#24496a, #365f82); }
          tbody tr:nth-child(even) { background-color: #d8e9ef; }
          #total { border-bottom: 3px solid #802040; }
        </style>
        <table>
          <thead><tr><th>Heading</th><th>Coupon</th></tr></thead>
          <tbody>
            <tr><td bgcolor="#efd688">\(longCell)</td><td>12</td></tr>
            <tr id="stripe"><td id="total">Total</td><td>12</td></tr>
          </tbody>
        </table>
        """
        let rich = try richText(for: text, type: .html, data: Data(html.utf8))
        let note = try compactReadingNote(for: ClipItem(content: text, richText: rich), mode: .richText([.html]))
        defer { note.close() }
        let paint = """
        [ ['thead', 'backgroundImage'], ['th', 'color'], ['#stripe', 'backgroundColor'],
          ['td[bgcolor], tbody td', 'backgroundColor'], ['#total', 'borderBottomColor'], ['#total', 'borderBottomWidth']
        ].map(([selector, property]) => getComputedStyle(document.querySelector(selector))[property])
        """
        let original = try await waitForDesktopNoteWebView(in: note, format: "HTML")
        let originalPaint = try await original.evaluateJavaScript(paint) as? [String]
        let colors = try XCTUnwrap(originalPaint)
        XCTAssertEqual(Array(colors.dropFirst()), [
            "rgb(255, 255, 255)", "rgb(216, 233, 239)", "rgb(239, 214, 136)", "rgb(128, 32, 64)", "3px"
        ])
        XCTAssertTrue(colors.first?.hasPrefix("linear-gradient(") == true)

        try selectDesktopNoteDisplayMode(.fitHTML, in: note)
        let fitted = try await waitForDesktopNoteWebView(in: note, format: DesktopNoteDisplayMode.fitHTML.label)
        let fittedPaint = try await fitted.evaluateJavaScript(paint) as? [String]
        XCTAssertEqual(fittedPaint, colors)
        let scroll = try await fitted.evaluateJavaScript("""
        (() => {
          const table = document.querySelector('table');
          const wrapper = table.parentElement;
          wrapper.scrollLeft = wrapper.scrollWidth;
          return wrapper.scrollLeft > 0 && document.documentElement.scrollWidth <= innerWidth + 1;
        })()
        """) as? Bool
        XCTAssertEqual(scroll, true)
    }

    func testFittedHTMLShowsTheLabelAtTheTopOfATallMergedCell() async throws {
        let text = "Group name\nLine item"
        let rows = String(repeating: "<tr><td>Line item</td></tr>", count: 16)
        let html = """
        <table>
            <tr>
                <td id="group" rowspan="17" style="background:#ccefff"><span>Group name</span></td>
                <td>Line item</td>
            </tr>
            \(rows)
        </table>
        """
        let rich = try richText(for: text, type: .html, data: Data(html.utf8))
        let note = try compactReadingNote(for: ClipItem(content: text, richText: rich), mode: .fitHTML)
        defer { note.close() }
        let fitted = try await waitForDesktopNoteWebView(in: note, format: DesktopNoteDisplayMode.fitHTML.label)
        let result = try await fitted.evaluateJavaScript("""
        (() => {
          const cell = document.querySelector('#group');
          const bounds = cell.getBoundingClientRect();
          const label = cell.querySelector('span').getBoundingClientRect();
          return [bounds.height > innerHeight, label.top - bounds.top < 12, label.bottom <= innerHeight,
                  getComputedStyle(cell).backgroundColor === 'rgb(204, 239, 255)'];
        })()
        """) as? [Bool]
        XCTAssertEqual(result, [true, true, true, true])
    }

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

        try selectDesktopNoteDisplayMode(.fitHTML, in: note)
        let fittedLabel = DesktopNoteDisplayMode.fitHTML.label
        let fitted = try await waitForDesktopNoteWebView(in: note, format: fittedLabel)
        let fittedHTML = try await fitted.evaluateJavaScript("""
        document.querySelector('meta[name="kipple-fit-html"]') && document.querySelector('p').textContent
        """) as? String
        XCTAssertEqual(fittedHTML, paragraph)
        let fittedNative = try await displayedRichText(in: note, format: fittedLabel)
        XCTAssertEqual(fittedNative.string, tail)
    }
}

private extension DesktopNoteFormattedTextTests {
    func verifyShortcutCopiesImageAndLink(_ image: Data, as type: NSPasteboard.PasteboardType) async throws {
        let text = "Caption link"
        let html = "<p><a href='https://example.invalid/'>Caption link</a></p>"
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let reader = ClipboardReader(pasteboard: pasteboard) { .alwaysAllow }
        let repository = try SwiftDataRepository.make(inMemory: true)
        let service = ModernClipboardService(testRepository: repository, clipboardReader: reader)
        let adapter = ModernClipboardServiceAdapter(modernService: service, refreshPeriodically: false)
        let coordinator = DesktopNoteWindowCoordinator(adapter: adapter) {}
        let input = ClipboardReader.ComparisonInput(text: "", bundleID: nil, webPageURL: nil, windowBounds: nil)
        let writeSelection = {
            let caption = NSPasteboardItem()
            caption.setString(text, forType: .string)
            caption.setString(html, forType: .html)
            let picture = NSPasteboardItem()
            picture.setData(image, forType: type)
            pasteboard.clearContents()
            return pasteboard.writeObjects([caption, picture])
        }

        await coordinator.postCopiedSelection { reader, stamp in
            await ComparisonClipboardCopy.confirmDesktopNoteCopy(
                reader: reader, at: stamp, input: input, refresh: { nil },
                takeCopy: { before in
                    await ComparisonClipboardCopy.keepNativeCopy(
                        reader: reader, stamp: before, isCurrent: { true }, sendCopy: writeSelection
                    )
                }
            )
        }
        let history = await service.getHistory()
        XCTAssertEqual(history.map(\.content), [text])
        let item = try XCTUnwrap(history.first)
        let note = try XCTUnwrap(NSApp.windows.compactMap { $0 as? DesktopNotePanel }.first {
            $0.noteContentController.hostingController.rootView.item.id == item.id
        })
        defer { note.close() }
        XCTAssertEqual(item.richText?.items.count, 2)
        XCTAssertEqual(item.richText?.items.last?[type.rawValue], image)
        _ = try await waitForDesktopNoteWebView(in: note, format: DesktopNoteDisplayMode.fitHTML.label)
        try await verifyCopiedImageAndLink(in: note)
        XCTAssertGreaterThanOrEqual(ClipboardRichText.write(item, to: pasteboard), 0)
        XCTAssertEqual(pasteboard.pasteboardItems?.last?.data(forType: type), image)
    }

    func verifyCopiedImageAndLink(in note: DesktopNotePanel) async throws {
        for _ in 0..<100 {
            var hasImage = false
            var hasLink = false
            for view in note.noteContentController.webViews {
                let result = try await view.evaluateJavaScript("""
                [document.images[0]?.naturalWidth === 1,
                 document.links[0]?.getAttribute('href') === 'https://example.invalid/']
                """) as? [Bool]
                hasImage = hasImage || result?.first == true
                hasLink = hasLink || result?.last == true
            }
            if hasImage && hasLink { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("The shortcut note should display the copied image and link.")
    }

    func verifyFittedHTMLColors(in view: DesktopNoteWebView) async throws {
        let colors = try await view.evaluateJavaScript("""
        ['#first', '#first a', '#emphasis', '#second'].map(selector => {
          const style = getComputedStyle(document.querySelector(selector));
          return [style.color, style.backgroundColor];
        })
        """)
        XCTAssertEqual(colors as? [[String]], [
            ["rgb(36, 18, 61)", "rgb(247, 223, 132)"], ["rgb(36, 18, 61)", "rgba(0, 0, 0, 0)"],
            ["rgb(119, 23, 71)", "rgba(0, 0, 0, 0)"], ["rgb(255, 255, 255)", "rgb(24, 49, 83)"]
        ])
        let plainColor = try await view.evaluateJavaScript("document.querySelector('#last').style.color") as? String
        XCTAssertEqual(plainColor, "")
        let readableGradient = try await view.evaluateJavaScript("""
        getComputedStyle(document.querySelector('#gradient')).color === getComputedStyle(document.body).color
        """) as? Bool
        XCTAssertEqual(readableGradient, true)
    }

    func verifyFittedHTMLLayout(in view: DesktopNoteWebView) async throws {
        let checks = try await view.evaluateJavaScript("""
        (() => {
          const first = document.querySelector('#first').getBoundingClientRect();
          const second = document.querySelector('#second').getBoundingClientRect();
          const emphasis = getComputedStyle(document.querySelector('#emphasis'));
          const picture = document.querySelector('#picture');
          const table = document.querySelector('table').parentElement;
          const imageFits = picture.getBoundingClientRect().right <= table.getBoundingClientRect().right + 1;
          table.scrollLeft = table.scrollWidth;
          return [
            second.top >= first.bottom && Math.abs(second.left - first.left) < 1,
            emphasis.fontWeight === '700' && emphasis.fontStyle === 'italic',
            document.querySelector('a').href === 'https://example.org/page',
            getComputedStyle(document.querySelector('li')).display === 'list-item',
            getComputedStyle(document.querySelector('#hidden')).display === 'none',
            picture.naturalWidth > picture.width && imageFits &&
              Math.abs(picture.width / picture.height - 4) < 0.1,
            table.scrollLeft > 0 && document.documentElement.scrollWidth <= innerWidth + 1
          ];
        })()
        """)
        XCTAssertEqual(checks as? [Bool], Array(repeating: true, count: 7))
    }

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
