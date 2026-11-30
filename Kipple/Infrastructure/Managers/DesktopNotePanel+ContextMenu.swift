import AppKit

extension DesktopNotePanel {
    static let contextClickMonitor = NSEvent.addLocalMonitorForEvents(
        matching: [.rightMouseDown, .leftMouseDown]
    ) { event in
        guard isContextClick(event), !(event.window is DesktopNotePanel) else { return event }
        // Context clicks can arrive without the note as their event window.
        let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
        guard let (note, location) = noteUnderPointer(at: point),
              let click = note.contextEvent(event, at: location) else { return event }
        note.handleContextClick(click)
        return nil
    }

    static func isContextClick(_ event: NSEvent) -> Bool {
        event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
    }

    func handleContextClick(_ event: NSEvent) {
        guard !showingContextMenu else { return }
        cancelSourceLinkOpen()
        cancelPointerGesture()
        clearPointerCursor()
        showingContextMenu = true
        defer {
            showingContextMenu = false
            Self.refreshPointerCursorAfterTracking()
        }

        if let context = contextMenu(for: event) {
            let location = context.view.convert(event.locationInWindow, from: nil)
            context.menu.popUp(positioning: nil, at: location, in: context.view)
        }
    }

    func contextMenu(for event: NSEvent) -> (menu: NSMenu, view: NSView)? {
        let point = event.locationInWindow
        guard let contentView else { return nil }
        if let menu = sourceLinkMenu(at: point) { return (menu, contentView) }
        if let editor {
            if isPoint(point, in: editor.titleField) {
                guard editor.titleField.currentEditor() != nil || makeFirstResponder(editor.titleField),
                      let fieldEditor = editor.titleField.currentEditor() as? NSTextView else { return nil }
                return editorContextMenu(in: fieldEditor)
            }
            let location = editor.textView.convert(point, from: nil)
            return editor.textView.visibleRect.contains(location) ? editorContextMenu(in: editor.textView) : nil
        }
        guard initialPointerGesture(at: point) != nil else { return nil }
        let menu = automaticSizeMenu(at: point) ?? NSMenu()
        // Build the menu without replacing the existing selection.
        addSelectionActions(to: menu)
        return menu.items.isEmpty ? nil : (menu, contentView)
    }

    private func editorContextMenu(in textView: NSTextView) -> (menu: NSMenu, view: NSView)? {
        guard let menu = NSTextView.defaultMenu?.copy() as? NSMenu else { return nil }
        for item in menu.items where item.target == nil {
            if let action = item.action, textView.responds(to: action) { item.target = textView }
        }
        if textView.selectedRanges.contains(where: { $0.rangeValue.length > 0 }) {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            addSearchItem(to: menu, for: textView)
        }
        return (menu, textView)
    }

    private func addSelectionActions(to menu: NSMenu) {
        if let webView = noteContentController.focusedWebView, !webView.selectedText.isEmpty {
            addWebSelectionActions(to: menu, for: webView)
            return
        }
        let action = #selector(NSText.copy(_:))
        guard noteContentController.selectionMayExist, let view = firstResponder as? NSView,
              view.window === self, view.responds(to: action) else { return }
        let title = AppSettings.shared.localizedString("Copy")
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        if let target = view as? NSUserInterfaceValidations, !target.validateUserInterfaceItem(item) { return }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        item.target = view
        menu.addItem(item)
        addSearchItem(to: menu, for: view)
    }

    private func addWebSelectionActions(to menu: NSMenu, for view: DesktopNoteWebView) {
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        let title = AppSettings.shared.localizedString("Copy")
        let copy = menu.addItem(withTitle: title, action: #selector(copyWebSelection(_:)), keyEquivalent: "")
        copy.target = self
        copy.representedObject = view
        addSearchItem(to: menu, for: view)
    }

    @objc private func copyWebSelection(_ sender: NSMenuItem) {
        guard let view = sender.representedObject as? DesktopNoteWebView, view.window === self else { return }
        view.copyPageSelection()
    }

    private func addSearchItem(to menu: NSMenu, for view: NSView) {
        let title = AppSettings.shared.localizedString("Search with Google")
        let item = menu.addItem(withTitle: title, action: #selector(searchSelectionWithGoogle(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = view
    }

    @objc private func searchSelectionWithGoogle(_ sender: NSMenuItem) {
        guard let view = sender.representedObject as? NSView, view.window === self else { return }
        if let text = selectedText(in: view) {
            openGoogleSearch(for: text)
            return
        }

        // Textual's selection responder only exposes its standard Copy command.
        let reader = ClipboardReader.shared
        let stamp = reader.observation
        Task { [weak self, weak view] in
            guard let self, let view else { return }
            let result = await ModernClipboardService.shared.performClipboardComparison(at: stamp) {
                guard view.window === self, self.firstResponder === view else { return .interrupted }
                return ComparisonClipboardCopy.captureLocalSelection(reader: reader, stamp: stamp) {
                    NSApp.sendAction(#selector(NSText.copy(_:)), to: view, from: self)
                }
            }
            if case let .restored(text, _, false) = result { openGoogleSearch(for: text) }
        }
    }

    private func selectedText(in view: NSView) -> String? {
        if let webView = view as? DesktopNoteWebView { return webView.selectedText }
        if let text = view.accessibilitySelectedText(), !text.isEmpty { return text }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let didWrite: Bool
        if let textView = view as? NSTextView {
            didWrite = textView.writeSelection(to: pasteboard, types: [.string])
        } else {
            didWrite = (view as? NSServicesMenuRequestor)?.writeSelection?(to: pasteboard, types: [.string]) == true
        }
        return didWrite ? pasteboard.string(forType: .string) : nil
    }

    private func openGoogleSearch(for text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.google.com"
        components.path = "/search"
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        // Search engines interpret an unescaped plus in a query as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        if let url = components.url { openLink(url) }
    }

    private func contextEvent(_ event: NSEvent, at point: NSPoint) -> NSEvent? {
        NSEvent.mouseEvent(
            with: .rightMouseDown, location: point, modifierFlags: event.modifierFlags,
            timestamp: event.timestamp, windowNumber: windowNumber, context: nil,
            eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure
        )
    }

    func automaticSizeMenu(at point: NSPoint) -> NSMenu? {
        guard editor == nil, manualSize != nil, case .move = initialPointerGesture(at: point) else { return nil }
        let menu = NSMenu()
        let title = AppSettings.shared.localizedString("Fit Note to Content")
        menu.addItem(withTitle: title, action: #selector(fitNoteToContent), keyEquivalent: "").target = self
        return menu
    }

    private func sourceLinkMenu(at point: NSPoint) -> NSMenu? {
        guard let url = sourceWebURL(at: point) else { return nil }
        let menu = NSMenu()
        if editor == nil { addSelectionActions(to: menu) }
        let title = AppSettings.shared.localizedString("Copy URL")
        let item = menu.addItem(withTitle: title, action: #selector(copySourceURL(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        item.representedObject = url.absoluteString
        return menu
    }

    @objc private func copySourceURL(_ sender: NSMenuItem) {
        guard let address = sender.representedObject as? String else { return }
        noteContentController.hostingController.rootView.copyLink(address)
    }

    @objc private func fitNoteToContent() {
        guard editor == nil, manualSize != nil else { return }
        manualSize = nil
        reloadPreview(for: noteContentController.hostingController.rootView.item)
    }
}
