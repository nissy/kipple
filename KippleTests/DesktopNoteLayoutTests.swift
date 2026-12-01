import AppKit
import Carbon.HIToolbox
import XCTest
@testable import Kipple

@MainActor
final class DesktopNoteLayoutTests: XCTestCase {
    private let screenFrame = NSRect(x: 0, y: 0, width: 900, height: 700)

    func testNoteRendersAnOpaqueBackgroundInLightAndDarkAppearances() throws {
        let note = DesktopNotePanel(item: ClipItem(content: "Short note"), screenFrame: screenFrame)
        note.setContentSize(NSSize(width: 260, height: 160))
        defer { note.close() }
        let content = try XCTUnwrap(note.contentView)
        note.appearance = NSAppearance(named: .aqua)
        let light = try renderNoteBackground(in: content)
        let strip = note.colorStrip
        XCTAssertTrue(DesktopNoteColor.palette.contains(note.selectedColor))
        XCTAssertFalse(strip.isHidden)

        let orange = NSMenuItem()
        orange.representedObject = "Orange Note Color"
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("changeColor:"), to: note, from: orange))
        XCTAssertEqual(strip.layer?.backgroundColor, NSColor.systemOrange.cgColor)

        note.appearance = NSAppearance(named: .darkAqua)
        let dark = try renderNoteBackground(in: content)
        XCTAssertEqual(light.alphaComponent, 1)
        XCTAssertEqual(dark.alphaComponent, 1)
        XCTAssertGreaterThan(light.redComponent, dark.redComponent)
        XCTAssertEqual(strip.alphaValue, 1)
        XCTAssertEqual(strip.layer?.backgroundColor?.alpha, 1)
        XCTAssertFalse(strip.isHidden)

        let none = NSMenuItem()
        none.representedObject = "No Note Color"
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("changeColor:"), to: note, from: none))
        XCTAssertTrue(strip.isHidden)
    }

    func testColorMenuOffersThe16HTMLColorsAndSavesTheSelection() throws {
        let expected: [DesktopNoteColor: Int] = [
            .black: 0x000000, .silver: 0xC0C0C0, .gray: 0x808080, .white: 0xFFFFFF,
            .maroon: 0x800000, .red: 0xFF0000, .purple: 0x800080, .fuchsia: 0xFF00FF,
            .green: 0x008000, .lime: 0x00FF00, .olive: 0x808000, .yellow: 0xFFFF00,
            .navy: 0x000080, .blue: 0x0000FF, .teal: 0x008080, .aqua: 0x00FFFF
        ]
        let note = DesktopNotePanel(item: ClipItem(content: "Color sample"), screenFrame: screenFrame)
        defer { note.close() }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let itemID = UUID()
        note.onPlacementChange = { [weak note] in
            guard let note else { return }
            DesktopNotePlacement.save([itemID: note.placement], to: defaults)
        }
        let action = NSSelectorFromString("changeColor:")
        let menu = note.noteContentController.makeColorMenu(selected: .aqua, target: note, action: action)
        let items = menu.items.filter { !$0.isSeparatorItem }
        let colors = items.compactMap { ($0.representedObject as? String).flatMap(DesktopNoteColor.init(rawValue:)) }
        XCTAssertEqual(items.count, 17)
        XCTAssertEqual(Set(colors.dropLast()), Set(expected.keys))
        XCTAssertEqual(colors.last, DesktopNoteColor.none)

        for (item, color) in zip(items.dropLast(), colors.dropLast()) {
            let fill = try XCTUnwrap(color.fill)
            XCTAssertNotNil(item.image)
#if compiler(>=6.4)
            if #available(macOS 27.0, *) { XCTAssertEqual(item.preferredImageVisibility, .visible) }
#endif
            XCTAssertEqual(item.state, color == .aqua ? .on : .off)
            let rgb = [fill.redComponent, fill.greenComponent, fill.blueComponent]
                .reduce(0) { ($0 << 8) | Int(($1 * 255).rounded()) }
            XCTAssertEqual(rgb, expected[color])
            XCTAssertTrue(NSApp.sendAction(action, to: note, from: item))
            XCTAssertEqual(note.colorStrip.layer?.backgroundColor, fill.cgColor)
            XCTAssertEqual(DesktopNotePlacement.load(from: defaults)[itemID]?.color, color)
        }
    }

    private func renderNoteBackground(in content: NSView) throws -> NSColor {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        content.effectiveAppearance.performAsCurrentDrawingAppearance {
            content.draw(NSRect(x: 0, y: 0, width: 1, height: 1))
        }
        let sample = bitmap.colorAt(x: 0, y: 0)
        return try XCTUnwrap(sample?.usingColorSpace(.deviceRGB))
    }

    func testNoteFitsShortAndWrappedContentAndCapsInitialHeight() {
        let area = NSRect(x: 0, y: 0, width: 1600, height: 700)
        let short = DesktopNotePanel(item: ClipItem(content: "Short note"), screenFrame: area)
        let wrapped = DesktopNotePanel(
            item: ClipItem(content: String(repeating: "Text that wraps across lines. ", count: 7)),
            screenFrame: area
        )
        let long = DesktopNotePanel(
            item: ClipItem(content: String(repeating: "Another line\n", count: 90)),
            screenFrame: area
        )
        defer {
            [short, wrapped, long].forEach { $0.close() }
        }

        XCTAssertLessThan(short.frame.width, wrapped.frame.width)
        XCTAssertLessThan(short.frame.height, wrapped.frame.height)
        XCTAssertLessThan(wrapped.frame.height, long.frame.height)
        XCTAssertEqual(long.frame.height, area.height)
        XCTAssertTrue(short.title.isEmpty)
        XCTAssertEqual(short.titleVisibility, .hidden)
    }

    func testAutomaticWidthAdaptsToTheWorkAreaAndReducesWrappingOnWiderScreens() {
        let item = ClipItem(content: String(repeating: "A long phrase that can wrap onto the next line. ", count: 9))
        let smallArea = NSRect(x: -480, y: 25, width: 480, height: 540)
        let largeArea = NSRect(x: 0, y: -200, width: 1600, height: 900)
        let narrow = DesktopNotePanel(item: item, screenFrame: smallArea, displayMode: .plainText)
        let wide = DesktopNotePanel(item: item, screenFrame: largeArea, displayMode: .plainText)
        defer { [narrow, wide].forEach { $0.close() } }

        let narrowWidth = narrow.frame.width
        let wideWidth = wide.frame.width
        XCTAssertEqual(narrowWidth, narrow.minSize.width)
        XCTAssertGreaterThan(narrowWidth, 160)
        XCTAssertGreaterThan(wideWidth, narrowWidth)
        XCTAssertLessThanOrEqual(wideWidth, 533)
        XCTAssertLessThan(wide.frame.height, narrow.frame.height)
        XCTAssertTrue(smallArea.contains(narrow.frame))
        XCTAssertTrue(largeArea.contains(wide.frame))

        let short = item.replacingContent(with: "Ready")
        narrow.update(from: short)
        wide.update(from: short)
        XCTAssertEqual(narrow.frame.width, wide.frame.width)
        XCTAssertLessThan(wide.frame.width, wideWidth)
    }

    func testAutomaticWidthStaysInsideTheRightEdge() {
        let item = ClipItem(content: "Short note")
        let area = NSRect(x: 0, y: 0, width: 1600, height: 900)
        let note = DesktopNotePanel(item: item, screenFrame: area, displayMode: .plainText)
        defer { note.close() }
        let top = area.maxY - 30
        let originalWidth = note.frame.width
        note.setFrameTopLeftPoint(NSPoint(x: area.maxX - originalWidth, y: top))

        note.update(from: item.replacingContent(with: String(repeating: "A longer line of text. ", count: 20)))

        XCTAssertGreaterThan(note.frame.width, originalWidth)
        XCTAssertLessThanOrEqual(note.frame.width, 533)
        XCTAssertEqual(note.frame.maxX, area.maxX)
        XCTAssertEqual(note.frame.maxY, top)
        XCTAssertTrue(area.contains(note.frame))
    }

    func testAutomaticNoteRefitsWhenTheWorkAreaChanges() throws {
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let smaller = NSRect(x: screen.minX, y: screen.minY, width: min(screen.width * 0.65, 2048), height: screen.height)
        let item = ClipItem(content: String(repeating: "A paragraph with text that wraps to fit the note. ", count: 14))
        let note = DesktopNotePanel(item: item, screenFrame: screen, displayMode: .plainText)
        defer { note.close() }
        let saved = NSRect(x: smaller.minX + 40, y: smaller.maxY - 300, width: floor(smaller.width / 3), height: 250)
        note.restorePlacement(.init(frame: saved, color: .none, usesManualSize: false), in: smaller)
        note.orderFrontRegardless()
        NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: note)

        XCTAssertGreaterThan(note.frame.width, saved.width)
        XCTAssertLessThanOrEqual(note.frame.width, max(note.minSize.width, floor(screen.width / 3)))
        XCTAssertEqual(note.frame.maxY, saved.maxY)
        XCTAssertTrue(screen.contains(note.frame))
    }

    func testRestoringAnOversizedNoteAppliesTheNewLimitInAutomaticMode() {
        let area = NSRect(x: 0, y: 0, width: 1600, height: 900)
        let item = ClipItem(content: String(repeating: "A long note with several lines of text. ", count: 12))
        let note = DesktopNotePanel(item: item, screenFrame: area, displayMode: .plainText)
        defer { note.close() }
        let saved = NSRect(x: 50, y: 500, width: 640, height: 200)
        note.restorePlacement(.init(frame: saved, color: .none, usesManualSize: false), in: area)
        XCTAssertEqual(note.frame.width, 533)
        XCTAssertEqual(note.frame.maxY, saved.maxY)
        XCTAssertFalse(note.placement.usesManualSize)

        note.restorePlacement(.init(frame: saved, color: .none, usesManualSize: true), in: area)
        XCTAssertEqual(note.frame, saved)
        XCTAssertTrue(note.placement.usesManualSize)
    }

    func testLongUnbrokenEmojiNoteKeepsAllTextSelectableInBothModes() throws {
        let text = String(repeating: "😀", count: 80_000)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        for mode: DesktopNoteDisplayMode? in [.plainText, nil] {
            let note = DesktopNotePanel(item: ClipItem(content: text), screenFrame: screenFrame, displayMode: mode)
            defer { note.close() }
            let content = try XCTUnwrap(note.contentView)
            content.layoutSubtreeIfNeeded()
            let scroll = try XCTUnwrap(firstScrollView(in: content) as? DesktopNoteLongText.ScrollView)
            let textView = try XCTUnwrap(scroll.documentView as? NSTextView)
            XCTAssertEqual(textView.string, text)
            XCTAssertLessThanOrEqual(note.frame.height, screenFrame.height)

            let fullRange = NSRange(location: 0, length: text.utf16.count)
            textView.scrollRangeToVisible(NSRange(location: fullRange.upperBound - 2, length: 2))
            XCTAssertGreaterThan(scroll.contentView.bounds.minY, 0)
            textView.setSelectedRange(fullRange)
            XCTAssertEqual(textView.selectedRange(), fullRange)
            XCTAssertTrue(textView.writeSelection(to: pasteboard, types: textView.writablePasteboardTypes))
            XCTAssertTrue(pasteboard.string(forType: .string) == text)
        }
    }

    func testMarkdownNoteFitsItsRenderedBodyWithoutMovingItsTopEdge() async throws {
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let content = """
        # Work items

        ## Release

        | Item | Status |
        | --- | --- |
        | Review | Done |
        | Publish | Waiting |

        ```
        make run
        ```

        ## Next steps

        Follow up after the release.
        """
        var item = ClipItem(content: content)
        let note = DesktopNotePanel(item: item, screenFrame: screen, displayMode: nil)
        let topLeft = NSPoint(x: screen.minX + 40, y: screen.maxY - 40)
        note.setFrameTopLeftPoint(topLeft)
        let estimatedHeight = note.frame.height
        note.makeKeyAndOrderFront(nil)
        defer { note.close() }

        let webView = try await waitForDesktopNoteWebView(in: note)
        let tableMetrics = """
        [document.body.getBoundingClientRect().height, innerHeight,
         document.querySelector('table').scrollWidth, document.querySelector('.table-scroll').clientWidth]
        """
        var metrics: [Double] = []
        for _ in 0..<50 {
            let result = try await webView.evaluateJavaScript(tableMetrics)
            metrics = try XCTUnwrap(result as? [Double])
            if metrics[0] <= metrics[1] + 1, metrics[2] <= metrics[3] + 1 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertGreaterThan(note.frame.height, estimatedHeight)
        XCTAssertGreaterThan(metrics[0], 150)
        XCTAssertLessThanOrEqual(metrics[0], metrics[1] + 1)
        XCTAssertLessThanOrEqual(metrics[2], metrics[3] + 1)
        XCTAssertEqual(note.frame.minX, topLeft.x)
        XCTAssertEqual(note.frame.maxY, topLeft.y)

        item = item.replacingContent(with: "[Open](https://example.com/\(String(repeating: "a", count: 400)))")
        note.update(from: item)
        XCTAssertEqual(note.frame.width, note.minSize.width)
        XCTAssertEqual(note.frame.height, note.minSize.height)
        XCTAssertEqual(note.frame.maxY, topLeft.y)
    }

    func testRestoredAutomaticNoteKeepsItsSizeUntilTheContentChanges() async throws {
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let text = (1...6).map { "## Step \($0)\n\nReview the release notes." }.joined(separator: "\n\n")
        let item = ClipItem(content: text)
        let note = DesktopNotePanel(item: item, screenFrame: screen, displayMode: nil) { _, _, _ in }
        let width = min(265, DesktopNoteContent.maximumAutomaticWidth(screenWidth: screen.width, minimumWidth: note.minSize.width))
        let saved = NSRect(x: screen.minX + 40, y: screen.maxY - 220, width: width, height: 180)
        note.restorePlacement(DesktopNotePlacement(frame: saved, color: .none, usesManualSize: false), in: screen)
        note.makeKeyAndOrderFront(nil)
        defer { note.close() }

        let webView = try await waitForDesktopNoteWebView(in: note)
        let scrollable = try await webView.evaluateJavaScript("document.documentElement.scrollHeight > innerHeight")
        XCTAssertEqual(scrollable as? Bool, true)
        XCTAssertEqual(note.frame, saved)
        XCTAssertFalse(note.placement.usesManualSize)

        try desktopNoteEditButton(in: note).performClick(nil)
        let editor = try XCTUnwrap(note.firstResponder as? LiveEditorTextView)
        editor.string = "Unsaved draft"
        let escape = try desktopNoteKeyEvent(kVK_Escape, characters: "\u{1B}", modifiers: [], for: note)
        note.sendEvent(escape)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(note.frame, saved)
        XCTAssertFalse(note.placement.usesManualSize)

        note.update(from: item.replacingContent(with: "Ready"))
        XCTAssertLessThan(note.frame.height, saved.height)
        XCTAssertEqual(note.frame.maxY, saved.maxY)
    }

    func testMovingAScreenLimitedNoteUpGivesTheBodyMoreSpace() async throws {
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let item = ClipItem(content: "Follow-up")
        let note = DesktopNotePanel(item: item, screenFrame: screen)
        let top = NSPoint(x: screen.minX + 75, y: screen.minY + 175)
        note.setFrameTopLeftPoint(top)
        note.makeKeyAndOrderFront(nil)
        defer { note.close() }

        note.update(from: item.replacingContent(with: (1...20).map { "Item \($0)" }.joined(separator: "\n")))
        let view = try XCTUnwrap(note.contentView)
        let clip = try XCTUnwrap(firstScrollView(in: view)).contentView
        try await Task.sleep(for: .milliseconds(100))
        let before = note.frame
        XCTAssertEqual(before.minY, screen.minY)
        XCTAssertGreaterThan(clip.documentRect.height, clip.bounds.height)

        let start = NSPoint(x: before.width - 32, y: before.height - 48)
        let distance = screen.maxY - 40 - top.y
        note.sendEvent(try desktopNoteMouseEvent(.leftMouseDown, at: start, for: note))
        note.sendEvent(try desktopNoteMouseEvent(.leftMouseDragged, at: NSPoint(x: start.x, y: start.y + distance), for: note))
        note.sendEvent(try desktopNoteMouseEvent(.leftMouseUp, at: start, for: note))

        XCTAssertGreaterThan(note.frame.height, before.height)
        XCTAssertEqual(note.frame.minX, before.minX)
        XCTAssertEqual(note.frame.maxY, screen.maxY - 40)
        XCTAssertFalse(note.placement.usesManualSize)
    }

    func testFitToContentMenuResumesAutomaticSizing() async throws {
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let item = ClipItem(content: "Short note")
        let note = DesktopNotePanel(item: item, screenFrame: screen)
        defer { note.close() }
        let saved = NSRect(x: screen.minX + 75, y: screen.maxY - 280, width: 295, height: 200)
        note.restorePlacement(DesktopNotePlacement(frame: saved, color: .yellow, usesManualSize: true), in: screen)
        note.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(50))

        let text = try desktopNoteBodyPoint(in: note, x: 29)
        XCTAssertNil(note.automaticSizeMenu(at: text))
        let blank = NSPoint(x: 120, y: 65)
        let menu = try XCTUnwrap(note.automaticSizeMenu(at: blank))
        XCTAssertEqual(menu.items.first?.title, AppSettings.shared.localizedString("Fit Note to Content"))
        menu.performActionForItem(at: 0)

        XCTAssertFalse(note.placement.usesManualSize)
        XCTAssertEqual(note.placement.color, .yellow)
        XCTAssertEqual(note.frame.minX, saved.minX)
        XCTAssertEqual(note.frame.maxY, saved.maxY)
        XCTAssertLessThan(note.frame.width, saved.width)
        XCTAssertLessThan(note.frame.height, saved.height)
        XCTAssertNil(note.automaticSizeMenu(at: blank))

        let height = note.frame.height
        note.update(from: item.replacingContent(with: String(repeating: "Longer note content.\n", count: 12)))
        XCTAssertGreaterThan(note.frame.height, height)
    }

    private func firstScrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView { return scrollView }
        for child in view.subviews {
            if let scrollView = firstScrollView(in: child) { return scrollView }
        }
        return nil
    }

    func testNoteDisplaysTheHistoryTitle() {
        let title = "Review notes for the desktop release"
        let item = ClipItem(content: "Short note", metadata: ClipMetadata(title: title))
        let note = DesktopNotePanel(item: item, screenFrame: screenFrame)
        let untitled = DesktopNotePanel(item: ClipItem(content: "Short note"), screenFrame: screenFrame)
        defer {
            note.close()
            untitled.close()
        }

        XCTAssertEqual(note.title, title)
        XCTAssertGreaterThan(note.frame.height, untitled.frame.height)
    }

    func testManuallyResizedNoteKeepsSizeWhenItsContentOrDisplayModeChanges() throws {
        var item = ClipItem(content: "Short note")
        let note = DesktopNotePanel(item: item, screenFrame: screenFrame)
        note.setFrameTopLeftPoint(NSPoint(x: 40, y: 600))
        defer { note.close() }

        let start = note.frame
        simulateDesktopNoteLiveResize(note, to: NSSize(width: start.width + 120, height: start.height + 160))
        let resized = note.frame
        XCTAssertEqual(resized.width, start.width + 120)
        XCTAssertEqual(resized.height, start.height + 160)
        XCTAssertEqual(resized.minX, start.minX)
        XCTAssertEqual(resized.maxY, start.maxY)

        item = item.replacingContent(with: "# A longer note body\n\n" + String(repeating: "Note text.\n\n", count: 120))
        note.update(from: item)
        XCTAssertEqual(note.frame, resized)

        try selectDesktopNoteDisplayMode(.markdown, in: note)
        XCTAssertEqual(note.frame, resized)
    }

    func testManuallyResizedNoteReservesReadingSpaceWhenATitleIsAdded() {
        var item = ClipItem(content: "Note body")
        let note = DesktopNotePanel(item: item, screenFrame: screenFrame)
        note.setFrameTopLeftPoint(NSPoint(x: 40, y: 600))
        defer { note.close() }

        note.setContentSize(NSSize(width: 240, height: 160))
        simulateDesktopNoteLiveResize(note, to: note.minSize)
        let untitled = note.frame
        XCTAssertEqual(untitled.height, 86)

        item.metadata = ClipMetadata(title: "A long history title that wraps onto two lines")
        note.update(from: item)
        let titled = note.frame
        XCTAssertGreaterThan(titled.height, untitled.height)
        XCTAssertEqual(titled.width, untitled.width)
        XCTAssertEqual(titled.maxY, untitled.maxY)

        XCTAssertEqual(titled.height, note.minSize.height)
    }
}

extension DesktopNoteLayoutTests {
    func testWrappedPlainTextCanScrollToTheFinalLine() async throws {
        let text = String(repeating: "折り返しのある文章", count: 48) + "\n最後の行"
        let note = DesktopNotePanel(item: ClipItem(content: text), screenFrame: screenFrame, displayMode: .plainText)
        defer { note.close() }
        simulateDesktopNoteLiveResize(note, to: NSSize(width: 225, height: 140))
        note.orderFrontRegardless()
        let content = try XCTUnwrap(note.contentView)
        content.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(firstScrollView(in: content))
        for _ in 0..<50 {
            if note.textHitViews.allObjects.contains(where: { $0.lines.count > 20 }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let region = try XCTUnwrap(note.textHitViews.allObjects.first { $0.lines.count > 20 })
        let lastLine = try XCTUnwrap(region.lines.last)
        XCTAssertGreaterThan(scroll.contentView.documentRect.height, scroll.contentView.bounds.height)
        XCTAssertFalse(region.visibleRect.contains(lastLine))
        XCTAssertTrue(region.scrollToVisible(lastLine))
        content.layoutSubtreeIfNeeded()
        XCTAssertTrue(region.visibleRect.insetBy(dx: -1, dy: -1).contains(lastLine))
    }
}
