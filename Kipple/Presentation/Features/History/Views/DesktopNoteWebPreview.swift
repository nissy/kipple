import SwiftUI
import WebKit

struct DesktopNoteWebPreview: NSViewRepresentable {
    struct Page: Equatable {
        let markup: String
        let baseURL: URL?
        let font: NSFont
        var isMarkdown = false
        var fitsHTML = false

        @MainActor func document(renderID: String) -> String {
            let padding = HistoryItemPreviewContent.contentPadding
            let leftPadding = padding - DesktopNoteContent.colorStripWidth
            let source = (baseURL?.absoluteString ?? "").replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;")
            return """
            <!doctype html><html><head><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="
            default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'">
            <meta name="referrer" content="no-referrer">
            <meta name="kipple-render-id" content="\(renderID)">
            <meta name="kipple-source-url" content="\(source)">
            \(isMarkdown ? "<meta name=\"kipple-markdown\">" : "")
            \(fitsHTML ? "<meta name=\"kipple-fit-html\">" : "")
            <style>
            html { color-scheme: light dark; background: light-dark(#fff, #1e1e1e);
            --kipple-preview-width: calc(100vw - \(padding + leftPadding)px); }
            body { margin: 0 \(padding)px 8px \(leftPadding)px; color: CanvasText;
            background: transparent; overflow-wrap: anywhere; }
            img { max-width: 100%; height: auto; }
            \(fontStyle)
            </style></head>
            \(markup)
            </html>
            """
        }

        @MainActor private var fontStyle: String {
            var familyNames = [font.familyName].compactMap { $0 }
            // Markdown keeps its existing font stack.
            if !isMarkdown, let cascade = font.fontDescriptor.object(forKey: .cascadeList) as? [NSFontDescriptor] {
                familyNames += cascade.compactMap { NSFont(descriptor: $0, size: font.pointSize)?.familyName }
            }
            let families = familyNames.map { name in
                let escaped = name
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "'", with: "\\'")
                    .replacingOccurrences(of: "<", with: "\\3c ")
                return "'\(escaped)'"
            }
            let stack = (families + ["-apple-system", "sans-serif"]).joined(separator: ", ")
            guard isMarkdown else {
                return "html { font-family: \(stack); font-size: \(font.pointSize)px; }"
            }
            return """
            body { font: \(font.pointSize)px/1.45 \(stack); }
            p, ul, ol, blockquote, .table-scroll, pre { margin: 0 0 8px; }
            :last-child { margin-bottom: 0; }
            h1, h2, h3, h4, h5, h6 { margin: 0 0 5px; line-height: 1.25; font-weight: 600; }
            h1 { font-size: 1.24em; } h2 { font-size: 1.16em; } h3 { font-size: 1.08em; }
            h4, h5, h6 { font-size: 1em; }
            li > p { margin-bottom: 0; }
            ul, ol { padding-inline-start: 2em; }
            li:has(> input[type=checkbox]) { list-style: none; }
            input[type=checkbox] { margin: 0 0.3em 0 -1.35em; }
            blockquote { border-inline-start: 3px solid GrayText; padding-inline-start: 0.8em; }
            code { font-family: ui-monospace, monospace; font-size: 0.9em; }
            pre { white-space: pre-wrap; overflow-wrap: anywhere; overflow-x: auto; padding: 8px 12px;
            border: 1px solid color-mix(in srgb, CanvasText 20%, transparent);
            border-radius: 4px; background: color-mix(in srgb, CanvasText 6%, Canvas); }
            table { border-collapse: collapse; width: max-content; }
            .table-scroll { overflow-x: auto; }
            th, td { border: 1px solid color-mix(in srgb, CanvasText 20%, transparent); padding: 3px 6px; }
            th { text-align: start; }
            """
        }
    }

    let page: Page
    let onLayout: (DesktopNotePreviewLayout) -> Void
    var onHTMLValidation: (Bool) -> Void = { _ in }
    var measurementID: UUID?
    @Environment(\.openURL) private var openURL
    private static let websiteDataStore = WKWebsiteDataStore.nonPersistent()
    private static let networkBlocker = Task<WKContentRuleList?, Never> { @MainActor in
        do {
            return try await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "com.nissy.Kipple.DesktopNote.BlockNetwork",
                encodedContentRuleList: #"[{"trigger":{"url-filter":"^[a-z]+://"},"action":{"type":"block"}}]"#
            )
        } catch {
            // The document's CSP still prevents network loads if WebKit cannot compile the extra rule.
            SystemDiagnostics.failure("desktopNoteNetworkBlocker", error: error)
            return nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> DesktopNoteWebView {
        let coordinator = context.coordinator
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.websiteDataStore
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let contentController = config.userContentController
        contentController.add(coordinator, contentWorld: .defaultClient, name: "note")
        contentController.addUserScript(WKUserScript(
            source: Self.layoutScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
        let webView = DesktopNoteWebView(configuration: config)
        webView.underPageBackgroundColor = .clear
        webView.navigationDelegate = coordinator
        coordinator.webView = webView
        return webView
    }

    func updateNSView(_ view: DesktopNoteWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onLayout = onLayout
        coordinator.onHTMLValidation = onHTMLValidation
        coordinator.openLink = { _ = openURL($0) }
        let needsMeasurement = coordinator.measurementID != measurementID
        coordinator.measurementID = measurementID
        guard coordinator.page != page else {
            if needsMeasurement { coordinator.reportLastPageState() }
            return
        }
        coordinator.page = page
        coordinator.lastLayout = nil
        coordinator.lastHTMLVisibility = nil
        view.resetInteractions()
        let renderID = UUID().uuidString
        coordinator.renderID = renderID
        coordinator.navigation = nil
        view.stopLoading()
        Task { [weak coordinator, weak view, page] in
            let rules = await Self.networkBlocker.value
            guard let coordinator, let view, coordinator.renderID == renderID else { return }
            if !coordinator.hasNetworkBlocker, let rules {
                view.configuration.userContentController.add(rules)
                coordinator.hasNetworkBlocker = true
            }
            coordinator.navigation = view.loadHTMLString(page.document(renderID: renderID), baseURL: nil)
        }
    }

    static func dismantleNSView(_ view: DesktopNoteWebView, coordinator: Coordinator) {
        coordinator.renderID = nil
        coordinator.navigation = nil
        view.stopLoading()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "note", contentWorld: .defaultClient)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        weak var webView: DesktopNoteWebView?
        var page: Page?
        var navigation: WKNavigation?
        var measurementID: UUID?
        var renderID: String?
        var hasNetworkBlocker = false
        var onLayout: (DesktopNotePreviewLayout) -> Void = { _ in }
        var onHTMLValidation: (Bool) -> Void = { _ in }
        var openLink: (URL) -> Void = { _ in }
        var lastLayout: DesktopNotePreviewLayout?
        var lastHTMLVisibility: Bool?

        func reportLastPageState() {
            let layout = lastLayout
            let visibility = lastHTMLVisibility
            DispatchQueue.main.async { [onLayout, onHTMLValidation] in
                if let layout { onLayout(layout) }
                if let visibility { onHTMLValidation(visibility) }
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let view = webView, message.frameInfo.isMainFrame,
                  let values = message.body as? [String: Any], let id = values["id"] as? String, id == renderID,
                  let action = values["action"] as? String else { return }
            switch action {
            case "selection": view.selectedText = values["text"] as? String ?? ""
            case "keyboardLink":
                if let value = values["url"] as? String, let url = DesktopNoteWebView.allowedLink(value) { openLink(url) }
            case "layout": updateLayout(values, in: view)
            default: break
            }
        }

        private func updateLayout(_ values: [String: Any], in view: DesktopNoteWebView) {
            view.textRegions.lines = (values["lines"] as? [[Double]] ?? []).compactMap(Self.rect)
            view.links = (values["links"] as? [[String: Any]] ?? []).compactMap { link in
                guard let coordinates = link["rect"] as? [Double], let rect = Self.rect(coordinates),
                      let address = link["url"] as? String, let url = DesktopNoteWebView.allowedLink(address) else { return nil }
                return (rect, url)
            }
            view.scrollProgress = values["progress"] as? Double ?? 0
            guard let measuredHeight = values["height"] as? Double,
                  let viewportWidth = values["viewportWidth"] as? Double,
                  viewportWidth.isFinite, viewportWidth > 0,
                  measuredHeight.isFinite, measuredHeight > 0 else { return }
            let width = values["width"] as? Double
            let naturalWidth = width.flatMap { $0 > 0 && $0.isFinite ? CGFloat($0) : nil }
            let layout = DesktopNotePreviewLayout(width: viewportWidth, height: measuredHeight, preferredWidth: naturalWidth)
            guard layout != lastLayout else { return }
            lastLayout = layout
            onLayout(layout)
        }

        private static func rect(_ values: [Double]) -> NSRect? {
            guard values.count == 4, values.allSatisfy(\.isFinite) else { return nil }
            return NSRect(x: values[0], y: values[1], width: values[2], height: values[3])
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard navigation === self.navigation else { return }
            webView.evaluateJavaScript("globalThis.kippleReportLayout?.()", in: nil, in: .defaultClient, completionHandler: nil)
            guard page?.isMarkdown == false else { return }
            Task { [weak self, weak webView] in
                let visible = try? await webView?.evaluateJavaScript(
                    "document.body?.innerText.trim() !== '' || !!document.body?.querySelector('img, hr, svg, math')",
                    in: nil, contentWorld: .defaultClient
                ) as? Bool
                guard self?.navigation === navigation else { return }
                self?.reportHTMLVisibility(visible == true)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            if navigation === self.navigation { reportHTMLVisibility(false) }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            if navigation === self.navigation { reportHTMLVisibility(false) }
        }

        private func reportHTMLVisibility(_ isVisible: Bool) {
            lastHTMLVisibility = isVisible
            onHTMLValidation(isVisible)
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // Successive previews can enqueue local documents before WebKit evaluates their navigation.
            guard action.navigationType == .other,
                  action.targetFrame?.isMainFrame == true, action.request.url?.absoluteString == "about:blank"
            else { return .cancel }
            return .allow
        }
    }
}

private extension DesktopNoteWebPreview {
    static let layoutScript = """
    (() => {
        const id = document.querySelector('meta[name="kipple-render-id"]')?.content;
        const send = value => window.webkit.messageHandlers.note.postMessage({id, ...value});
        const body = document.body;
        if (!body) return;
        const sourceURL = document.querySelector('meta[name="kipple-source-url"]')?.content;
        const address = link => {
            const href = link.getAttribute('href');
            if (URL.canParse(href)) return href;
            return sourceURL && URL.canParse(href, sourceURL) ? new URL(href, sourceURL).href : '';
        };
        const markdown = document.querySelector('meta[name="kipple-markdown"]');
        const fittedHTML = document.querySelector('meta[name="kipple-fit-html"]');
        const tableScrollClass = fittedHTML ? 'kipple-table-scroll' : 'table-scroll';
        const tableScrollSelector = '.' + tableScrollClass;
        const root = document.documentElement;
        \(DesktopNoteHTML.fitLayoutScript)
        if (fittedHTML) fitHTMLToNote(root, body);
        if (markdown || fittedHTML) {
            for (const table of body.querySelectorAll('table')) {
                const wrapper = document.createElement('div');
                wrapper.className = tableScrollClass;
                table.before(wrapper);
                wrapper.append(table);
            }
        } else {
            // Pasted excerpts may carry the source page's ellipsis, line clamp or fixed-height card styles.
            root.style.setProperty('overflow', 'auto', 'important');
            const clipped = [];
            for (const element of [body, ...body.querySelectorAll('*')]) {
                const style = getComputedStyle(element);
                if (style.display === 'none') continue;
                if (style.getPropertyValue('text-wrap-mode') === 'nowrap') {
                    element.style.setProperty('text-wrap-mode', 'wrap', 'important');
                    element.style.setProperty('max-inline-size', '100%', 'important');
                }
                if (style.overflowWrap !== 'anywhere') {
                    element.style.setProperty('overflow-wrap', 'anywhere', 'important');
                }
                if (style.textOverflow.includes('ellipsis')) {
                    element.style.setProperty('text-overflow', 'clip', 'important');
                }
                for (const property of ['line-clamp', '-webkit-line-clamp']) {
                    const clamp = style.getPropertyValue(property);
                    if (clamp && clamp !== 'none') element.style.setProperty(property, 'none', 'important');
                }
                if (style.overflowY === 'hidden' || style.overflowY === 'clip') clipped.push(element);
            }
            // Expanding nested cards first lets their parents measure the unabridged body.
            for (const element of clipped.reverse()) {
                if (element.scrollHeight <= element.clientHeight + 1 || !element.innerText?.trim()) continue;
                element.style.setProperty('height', 'auto', 'important');
                element.style.setProperty('max-height', 'none', 'important');
                element.style.setProperty('overflow-y', 'visible', 'important');
            }
        }
        const maximumFontSize = 16;
        const adjustedFonts = new Map();
        const limitHTMLFontSizes = () => {
            // Re-evaluate the source styles so media queries can take effect after a resize.
            for (const [element, {original, priority}] of adjustedFonts) {
                if (original) element.style.setProperty('font-size', original, priority);
                else element.style.removeProperty('font-size');
            }
            adjustedFonts.clear();
            // Read descendants first so small text sized in em, rem or percent keeps its source size.
            for (const element of [root, body, ...body.querySelectorAll('*')]) {
                if (!element.style) continue;
                const size = parseFloat(getComputedStyle(element).fontSize);
                if (!Number.isFinite(size) || (size <= maximumFontSize && !adjustedFonts.has(element.parentElement))) {
                    continue;
                }
                adjustedFonts.set(element, {
                    size: Math.min(size, maximumFontSize),
                    original: element.style.getPropertyValue('font-size'),
                    priority: element.style.getPropertyPriority('font-size')
                });
            }
            for (const [element, {size}] of adjustedFonts) {
                element.style.setProperty('font-size', size + 'px', 'important');
            }
        };
        const visibleBox = (rect, element) => {
            if (rect.width <= 0 || rect.height <= 0 || rect.bottom < 0 || rect.top > innerHeight) return null;
            let left = rect.left, right = rect.right;
            let viewport = markdown || fittedHTML ? element.closest(tableScrollSelector) : null;
            while (viewport) {
                const edge = viewport.getBoundingClientRect().left + viewport.clientLeft;
                left = Math.max(left, edge);
                right = Math.min(right, edge + viewport.clientWidth);
                viewport = viewport.parentElement?.closest(tableScrollSelector);
            }
            return right > left ? [left, rect.y, right - left, rect.height] : null;
        };
        const intrinsicWidth = () => {
            const style = getComputedStyle(body);
            const margins = (parseFloat(style.marginLeft) || 0) + (parseFloat(style.marginRight) || 0);
            const declaredWidth = body.computedStyleMap?.().get('width');
            if (declaredWidth?.unit === 'px') {
                return Math.max(body.scrollWidth, body.getBoundingClientRect().width) + margins;
            }
            const original = body.style.getPropertyValue('width');
            const priority = body.style.getPropertyPriority('width');
            // Measure before wrapping, then immediately restore the stylesheet's layout.
            body.style.setProperty('width', 'max-content', 'important');
            const natural = Math.max(body.scrollWidth, body.getBoundingClientRect().width);
            if (original) body.style.setProperty('width', original, priority);
            else body.style.removeProperty('width');
            return natural + margins;
        };
        let shouldLimitFonts = !markdown, shouldMeasureWidth = true, width = 0;
        const report = () => {
            if (shouldLimitFonts) {
                shouldLimitFonts = false;
                limitHTMLFontSizes();
            }
            if (shouldMeasureWidth) {
                shouldMeasureWidth = false;
                width = intrinsicWidth();
            }
            const lines = [], links = [];
            const walker = document.createTreeWalker(body, NodeFilter.SHOW_TEXT);
            const range = document.createRange();
            for (let text; lines.length < 4000 && (text = walker.nextNode()); ) {
                const element = text.parentElement;
                if (!text.textContent.trim() || element.closest('style, script')) continue;
                if (fittedHTML && getComputedStyle(element).visibility !== 'visible') continue;
                range.selectNodeContents(text);
                for (const rect of range.getClientRects()) {
                    const box = visibleBox(rect, element);
                    if (box) lines.push(box);
                }
            }
            for (const el of body.querySelectorAll('a[href], img, input[type=checkbox], hr')) {
                if (fittedHTML && getComputedStyle(el).visibility !== 'visible') continue;
                for (const rect of el.getClientRects()) {
                    const box = visibleBox(rect, el);
                    if (!box) continue;
                    if (el.tagName === 'A') links.push({rect: box, url: address(el)});
                    lines.push(box);
                }
            }
            const style = getComputedStyle(body);
            const bounds = body.getBoundingClientRect();
            const height = bounds.top + scrollY + Math.max(body.scrollHeight, bounds.height) +
                parseFloat(style.marginBottom || 0);
            const travel = document.documentElement.scrollHeight - innerHeight;
            send({action: 'layout', lines, links, height, width, viewportWidth: innerWidth,
                  progress: travel > 0 ? scrollY / travel : 0});
        };
        globalThis.kippleReportLayout = report;
        let queued = false;
        const schedule = () => {
            if (queued) return;
            queued = true;
            setTimeout(() => { queued = false; report(); }, 0);
        };
        const scheduleMeasurement = () => { shouldMeasureWidth = true; schedule(); };
        new ResizeObserver(scheduleMeasurement).observe(body);
        document.addEventListener('scroll', schedule, true);
        window.addEventListener('resize', () => {
            shouldLimitFonts = !markdown;
            scheduleMeasurement();
        });
        document.addEventListener('load', scheduleMeasurement, true);
        document.addEventListener('selectionchange', () => {
            send({action: 'selection', text: String(getSelection())});
        });
        document.addEventListener('click', event => {
            const link = event.target.closest('a[href]');
            if (!link) return;
            event.preventDefault();
            if (event.isTrusted && event.detail === 0) send({action: 'keyboardLink', url: address(link)});
        }, true);
        report();
    })();
    """
}

@MainActor
final class DesktopNoteWebView: WKWebView {
    let textRegions = DesktopNoteTextHitView()
    var links: [(NSRect, URL)] = []
    var selectedText = ""
    var scrollProgress = 0.0

    init(configuration: WKWebViewConfiguration) {
        super.init(frame: .zero, configuration: configuration)
        textRegions.allowsSelectionMargin = true
        textRegions.autoresizingMask = [.width, .height]
        addSubview(textRegions)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        (window as? DesktopNotePanel)?.noteContentController.registerWebView(self)
    }

    func link(at point: NSPoint) -> URL? {
        let local = textRegions.convert(point, from: nil)
        guard textRegions.visibleRect.contains(local), !isHiddenOrHasHiddenAncestor else { return nil }
        return links.first { $0.0.contains(local) }?.1
    }

    func clearPageSelection() {
        selectedText = ""
        evaluateJavaScript("getSelection()?.removeAllRanges()", in: nil, in: .defaultClient, completionHandler: nil)
    }

    func resetInteractions() {
        selectedText = ""
        links = []
        textRegions.lines = []
        scrollProgress = 0
    }

    @discardableResult
    func copyPageSelection(to pasteboard: NSPasteboard = .general) -> Bool {
        guard !selectedText.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(selectedText, forType: .string)
    }

    static func allowedLink(_ address: String) -> URL? {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              ["https", "http", "mailto"].contains(scheme) else { return nil }
        return url
    }
}
