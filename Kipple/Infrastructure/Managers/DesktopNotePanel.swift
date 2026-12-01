import AppKit
import Carbon.HIToolbox
import SwiftUI

final class DesktopNotePanel: NSPanel {
    private static let minimumResizeWidth: CGFloat = 170
    private static let desktopLevel = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
    static let toolbarItemSpace: CGFloat = 28
    let noteContentController: DesktopNoteContentController
    let colorStrip = NSView()
    private var sizingScreenFrame: NSRect
    let onSave: ((String?, String?, Bool) async throws -> Void)?
    let onChangeCategory: ((ClipCategoryChange) async throws -> Void)?
    let openLink: (URL) -> Void
    let copyItem: (ClipItem, @escaping () -> Void) -> Void
    var categoryControl: NSHostingView<DesktopNoteCategoryMenu>?
    var editorToolsButton: NSButton?
    var copyButton: NSButton?
    var editButton: NSButton?
    var latestCopyRequest: UUID?
    var copyFeedbackTask: Task<Void, Never>?
    var paletteButton: NSButton?
    var displayModeButton: NSButton?
    var controls: [NSView] = []
    var closeButton: NSButton?
    var displayMode: DesktopNoteDisplayMode? {
        didSet {
            if let displayMode, displayMode != oldValue { onDisplayModeChange?(displayMode) }
        }
    }
    var onDisplayModeChange: ((DesktopNoteDisplayMode) -> Void)?
    var selectedColor = DesktopNoteColor.none {
        didSet {
            colorStrip.layer?.backgroundColor = selectedColor.fill?.cgColor
            colorStrip.isHidden = selectedColor == .none
        }
    }
    let textHitViews = NSHashTable<DesktopNoteTextHitView>.weakObjects()
    var pointerGesture: PointerGesture?
    var pointerCursor: NSCursor?
    var showingContextMenu = false
    var pendingLink: URL?
    var sourceLinkOpenTask: Task<Void, Never>?
    var manualSize: NSSize?
    private var usesSavedFrame = false
    private var measuredPreviewSize: (id: UUID, size: NSSize)?
    private var preferredPreviewWidth: (id: UUID, width: CGFloat)?
    private var liveResizeStartSize: NSSize?
    private var foregroundTask: Task<Void, Never>?
    var editor: DesktopNoteEditor?
    private var previewSizeBeforeEditing: NSSize?
    private(set) var isSaving = false
    private var closeAfterSave = false
    var displayModeAfterSave: DesktopNoteDisplayMode?
    weak var sourceRegion: NSView?
    weak var sourceLinkRegion: NSView?
    var onPlacementChange: (() -> Void)?

    var placement: DesktopNotePlacement {
        let size = previewSizeBeforeEditing ?? frame.size
        let savedFrame = NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
        return DesktopNotePlacement(frame: savedFrame, color: selectedColor, usesManualSize: manualSize != nil)
    }

    override var canBecomeKey: Bool { true }
    var needsBackgroundCursor: Bool { !isKeyWindow || !NSApp.isActive }

    init(
        item: ClipItem,
        screenFrame: NSRect,
        displayMode: DesktopNoteDisplayMode? = nil,
        onSave: ((String?, String?, Bool) async throws -> Void)? = nil,
        onChangeCategory: ((ClipCategoryChange) async throws -> Void)? = nil,
        copyLink: @escaping (String) -> Void = { ModernClipboardServiceAdapter.shared.writeToClipboardOnly($0) },
        copyItem: @escaping (ClipItem, @escaping () -> Void) -> Void = {
            ModernClipboardServiceAdapter.shared.recopyFromHistory($0, onSuccess: $1)
        },
        openLink: @escaping (URL) -> Void = { _ = NSWorkspace.shared.open($0) }
    ) {
        var content = DesktopNoteContent(item: item, displayMode: displayMode, copyLink: copyLink)
        let size = content.estimatedWindowSize(in: screenFrame, minimumWidth: Self.minimumResizeWidth)
        sizingScreenFrame = screenFrame
        self.displayMode = displayMode ?? (content.formattingRequest == nil ? content.displayedMode : nil)
        self.onSave = onSave
        self.onChangeCategory = onChangeCategory
        self.copyItem = copyItem
        self.openLink = openLink
        noteContentController = DesktopNoteContentController(rootView: content)
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        // Stay immediately below regular application windows.
        level = Self.desktopLevel
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        title = HistoryItemPreviewContent.nonempty(item.title) ?? ""
        configurePreviewCallbacks(for: &content)
        noteContentController.setContent(content)
        contentViewController = noteContentController
        configureNativeFrame()
        installPointerTracking()
        setContentSize(size)
        installColorStrip(in: noteContentController.view)
        installControls(in: noteContentController.view, for: item)
        updateResizeLimits()
        resize(to: size)
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(didResize),
                                  name: NSWindow.didResizeNotification, object: self)
        notifications.addObserver(self, selector: #selector(willStartLiveResize),
                                  name: NSWindow.willStartLiveResizeNotification, object: self)
        notifications.addObserver(self, selector: #selector(didEndLiveResize),
                                  name: NSWindow.didEndLiveResizeNotification, object: self)
        notifications.addObserver(self, selector: #selector(didChangeScreen),
                                  name: NSWindow.didChangeScreenNotification, object: self)
        notifications.addObserver(self, selector: #selector(didChangeScreen),
                                  name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
    }

    func update(from item: ClipItem) {
        if let categoryControl, categoryControl.rootView.item.categoryIDs != item.categoryIDs {
            categoryControl.rootView.item = item
        }
        let previous = noteContentController.hostingController.rootView.item
        let headerChanged = item.title != previous.title || item.sourceApp != previous.sourceApp ||
            item.windowTitle != previous.windowTitle || item.metadata?.sourceWebURL != previous.metadata?.sourceWebURL
        guard item.content != previous.content || item.richText != previous.richText || headerChanged else { return }
        reloadPreview(for: item, headerChanged: headerChanged)
    }

    func restorePlacement(_ placement: DesktopNotePlacement, in screenFrame: NSRect) {
        selectedColor = placement.color
        sizingScreenFrame = screenFrame
        var size = placement.frame.size
        if !placement.usesManualSize {
            let maximum = DesktopNoteContent.maximumAutomaticWidth(screenWidth: screenFrame.width, minimumWidth: minSize.width)
            size.width = min(size.width, maximum)
        }
        usesSavedFrame = size.width == placement.frame.width
        let savedFrame = DesktopNotePlacement.fittedFrame(size: size, anchoredTo: placement.frame,
                                                          minimum: minSize, in: screenFrame)
        manualSize = placement.usesManualSize ? savedFrame.size : nil
        setFrame(savedFrame, display: false)
    }

    func reloadPreview(for item: ClipItem, headerChanged: Bool = false, restoringSize: NSSize? = nil) {
        let previous = noteContentController.hostingController.rootView
        let sameSourceURL = item.metadata?.sourceWebURL == previous.item.metadata?.sourceWebURL
        if !sameSourceURL { cancelSourceLinkOpen() }
        var content = DesktopNoteContent(item: item, displayMode: displayMode, copyLink: previous.copyLink)
        content.showsBody = editor == nil
        configurePreviewCallbacks(for: &content)
        if restoringSize == nil { usesSavedFrame = false }
        measuredPreviewSize = nil
        title = HistoryItemPreviewContent.nonempty(item.title) ?? ""
        noteContentController.setContent(content)
        resolveInitialDisplayMode()
        updateDisplayModeButton()
        updateResizeLimits()
        updateControlLabels()
        if headerChanged {
            editor?.updateHeader(height: content.headerHeight(at: frame.width))
        }
        if !inLiveResize, editor == nil {
            if let size = manualSize ?? restoringSize {
                resize(to: size)
            } else {
                resizeAutomatically(to: content.estimatedWindowSize(in: availableFrame, minimumWidth: minSize.width))
            }
            onPlacementChange?()
        } else if editor != nil {
            resize(to: frame.size)
        }
    }

    private func configurePreviewCallbacks(for content: inout DesktopNoteContent) {
        content.openURL = OpenURLAction { [weak self] url in
            guard let self else { return .discarded }
            // Body links open only after a click completes.
            if case .select(_, _, let anchor) = self.pointerGesture {
                if anchor == nil { self.pendingLink = url }
            } else {
                self.openLink(url)
            }
            return .handled
        }
        content.onDocumentLayout = { [weak self] layout, id in self?.fitRenderedDocument(layout, id: id) }
        content.onHTMLValidation = { [weak self] index, isVisible, id in
            self?.noteContentController.validateHTML(at: index, isVisible: isVisible, id: id)
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if Self.isContextClick(event) {
            handleContextClick(event)
            return
        }
        switch event.type {
        case .mouseMoved, .mouseEntered, .mouseExited, .cursorUpdate:
            handlePointerTracking(event)
            return
        case .leftMouseDown:
            if !isKeyWindow { makeKey() }
            if handleMouseDown(event) { return }
        case .leftMouseDragged:
            let point = event.locationInWindow
            switch pointerGesture {
            case .move(let start, _):
                pointerGesture = .move(start: start, didDrag: true)
                setPointerCursor(Self.moveCursor)
                let pointer = convertPoint(toScreen: point)
                setFrameOrigin(NSPoint(x: pointer.x - start.x, y: pointer.y - start.y))
                return
            case let .select(start, didDrag, anchor):
                let hasDragged = didDrag || pendingLink != nil || isPoint(start, in: sourceLinkRegion)
                    || hypot(point.x - start.x, point.y - start.y) >= 3
                if hasDragged { noteContentController.selectionMayExist = true }
                pointerGesture = .select(start: start, didDrag: hasDragged, anchor: anchor)
            case .sourceLink:
                pointerGesture = .sourceLink(didDrag: true)
                return
            case nil:
                break
            }
        case .leftMouseUp:
            if finishPointerGesture(event) { return }
            Self.refreshPointerCursorAfterTracking()
        case .scrollWheel:
            Self.refreshPointerCursorAfterTracking()
        case .keyDown:
            if handleNoteShortcut(event) { return }
            let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
            if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "c",
               noteContentController.focusedWebView?.copyPageSelection() == true { return }
            if editor == nil, firstResponder !== self { noteContentController.selectionMayExist = true }
        default:
            break
        }
        super.sendEvent(event)
    }

    override func performClose(_ sender: Any?) {
        if editor == nil {
            close()
        } else {
            closeAfterSave = true
            saveEditing()
        }
    }

    override func resignKey() {
        super.resignKey()
        clearPointerCursor()
        cancelPointerGesture()
        if editor == nil { noteContentController.clearSelection() }
        saveEditing()
        Self.refreshPointerCursorAfterTracking()
    }

    func showTemporarilyInFront() {
        foregroundTask?.cancel()
        level = .floating
        orderFrontRegardless()
        let deadline = ContinuousClock.now + .seconds(2)
        foregroundTask = Task { [weak self] in
            do { try await Task.sleep(until: deadline) } catch { return }
            self?.level = Self.desktopLevel
            self?.foregroundTask = nil
        }
    }

    override func close() {
        foregroundTask?.cancel()
        foregroundTask = nil
        cancelSourceLinkOpen()
        cancelPointerGesture()
        clearPointerCursor()
        removePointerTracking()
        super.close()
        Self.refreshPointerCursorAfterTracking()
    }

    override func orderOut(_ sender: Any?) {
        cancelSourceLinkOpen()
        cancelPointerGesture()
        clearPointerCursor()
        super.orderOut(sender)
        Self.refreshPointerCursorAfterTracking()
    }

    @objc func beginEditing() {
        guard editor == nil, onSave != nil else { return }
        let scrollProgress = noteContentController.previewScrollProgress
        let host = noteContentController.hostingController
        var content = host.rootView
        let editor = DesktopNoteEditor(
            title: content.item.title,
            text: content.item.content,
            onCancel: { [weak self] in self?.cancelEditing() },
            onSave: { [weak self] in self?.saveEditing(explicitly: true) }
        )
        content.showsBody = false
        noteContentController.setContent(content)

        previewSizeBeforeEditing = frame.size
        self.editor = editor
        clearCopyFeedback()
        copyButton?.isEnabled = false
        editButton?.isHidden = true
        editorToolsButton?.isHidden = false
        editor.install(in: noteContentController.view, headerHeight: content.headerHeight(at: frame.width))
        updateDisplayModeButton()
        updateResizeLimits()
        updateControlLabels()
        resize(to: frame.size)
        noteContentController.view.layoutSubtreeIfNeeded()
        makeKeyAndOrderFront(nil)
        editor.focus(in: self, scrollProgress: scrollProgress)
    }

    private func handleNoteShortcut(_ event: NSEvent) -> Bool {
        guard editor?.hasMarkedText != true else { return false }
        if event.keyCode == kVK_Escape {
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if !modifiers.isEmpty, editor?.handleShortcut(event) == true { return true }
            cancelEditing()
            return true
        }
        return editor?.handleShortcut(event) ?? false
    }

    private func cancelEditing() {
        if !isSaving { finishEditing(keepingPreviewSize: true) }
    }

    func saveEditing(explicitly: Bool = false) {
        guard let editor, let onSave, !isSaving else { return }
        editor.commitTextInput()
        let title = editor.editedTitle
        let text = editor.editedText
        guard title != nil || text != nil else {
            finishEditing(keepingPreviewSize: true)
            return
        }
        isSaving = true
        editor.setSaving(true)
        let allowsRemovingRichText = explicitly && editor.isConfirmingPlainTextSave
        Task { [weak self] in
            guard let self else { return }
            do {
                try await onSave(title, text, allowsRemovingRichText)
                isSaving = false
                finishEditing(keepingPreviewSize: false)
            } catch {
                isSaving = false
                closeAfterSave = false
                displayModeAfterSave = nil
                editor.setSaving(false)
                editor.showSaveError(error)
                updateResizeLimits()
                resize(to: frame.size)
            }
        }
    }

    private func finishEditing(keepingPreviewSize: Bool) {
        guard let editor else { return }
        let size = keepingPreviewSize && displayModeAfterSave == nil ? previewSizeBeforeEditing : nil
        self.editor = nil
        copyButton?.isEnabled = true
        editButton?.isHidden = false
        previewSizeBeforeEditing = nil
        editorToolsButton?.isHidden = true
        makeFirstResponder(nil)
        editor.view.removeFromSuperview()
        if let displayModeAfterSave {
            displayMode = displayModeAfterSave
            self.displayModeAfterSave = nil
        }
        reloadPreview(for: noteContentController.hostingController.rootView.item, restoringSize: size)
        if closeAfterSave {
            closeAfterSave = false
            close()
        }
    }

    func didLoadOriginalFormatting() {
        resolveInitialDisplayMode()
        updateDisplayModeButton()
        updateResizeLimits()
        if frame.width < minSize.width {
            resize(to: frame.size)
            onPlacementChange?()
        }
        updateControlLabels()
    }

    @objc private func didResize() {
        updateControlLabels()
        let content = noteContentController.hostingController.rootView
        editor?.updateHeader(height: content.headerHeight(at: frame.width))
    }
}

extension DesktopNotePanel {
    private func fitRenderedDocument(_ layout: DesktopNotePreviewLayout, id: UUID) {
        // Window changes must wait until the preview's layout transaction finishes.
        DispatchQueue.main.async { [weak self] in
            guard let self, isVisible, editor == nil, manualSize == nil,
                  liveResizeStartSize == nil, !inLiveResize else { return }
            let content = noteContentController.hostingController.rootView
            guard content.measurementID == id else { return }
            let previousFrame = frame
            if let width = layout.preferredWidth {
                let previousWidth = preferredPreviewWidth?.id == id ? (preferredPreviewWidth?.width ?? 0) : 0
                let bodyWidth = max(previousWidth, width)
                preferredPreviewWidth = (id, bodyWidth)
                let target = content.fittedWidth(forBodyWidth: bodyWidth, minimum: minSize.width, screenWidth: availableFrame.width)
                if !usesSavedFrame, target != frame.width {
                    resizeAutomatically(to: NSSize(width: target, height: frame.height))
                    if frame != previousFrame {
                        onPlacementChange?()
                        // The old height used different wrapping. Wait for layout at the new width.
                        return
                    }
                }
            }
            guard let height = layout.height, abs(layout.width - frame.width) <= 1 else { return }
            let fittedHeight = ceil(content.headerHeight(at: frame.width) + height) + DesktopNoteContent.controlsHeight
            let size = NSSize(width: frame.width, height: fittedHeight)
            measuredPreviewSize = (id, size)
            guard !usesSavedFrame else { return }
            resizeAutomatically(to: size)
            if frame != previousFrame { onPlacementChange?() }
        }
    }

    private func resolveInitialDisplayMode() {
        guard displayMode == nil, editor == nil, !noteContentController.isResolvingDisplayMode else { return }
        displayMode = noteContentController.hostingController.rootView.displayedMode
    }

    private func configureNativeFrame() {
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        // Blank-space dragging is handled by the note; AppKit still handles resizing.
        isMovable = false
        isOpaque = false
        hasShadow = true
        backgroundColor = .clear
    }

    private var availableFrame: NSRect {
        (isVisible ? screen?.visibleFrame : nil) ?? sizingScreenFrame
    }

    private func resizeAutomatically(to size: NSSize) {
        let screen = availableFrame
        let heightBelowTop = max(minSize.height, min(frame.maxY, screen.maxY) - screen.minY)
        resize(to: NSSize(width: size.width, height: min(size.height, heightBelowTop)))
    }

    @objc private func didChangeScreen() {
        if case .move = pointerGesture { return }
        let previousFrame = frame
        refitForScreenChange()
        if frame != previousFrame { onPlacementChange?() }
    }

    private func refitForScreenChange() {
        let screen = availableFrame
        guard screen != sizingScreenFrame, editor == nil, manualSize == nil,
              liveResizeStartSize == nil, !inLiveResize else { return }
        sizingScreenFrame = screen
        usesSavedFrame = false
        updateResizeLimits()
        let content = noteContentController.hostingController.rootView
        var size: NSSize
        if let preferred = preferredPreviewWidth, preferred.id == content.measurementID {
            let width = content.fittedWidth(forBodyWidth: preferred.width, minimum: minSize.width, screenWidth: screen.width)
            // A new viewport width will produce a new height measurement.
            size = NSSize(width: width, height: frame.height)
        } else {
            size = content.estimatedWindowSize(in: screen, minimumWidth: minSize.width)
        }
        if let measured = measuredPreviewSize, measured.id == content.measurementID, measured.size.width == size.width {
            size.height = measured.size.height
        }
        resizeAutomatically(to: size)
    }

    func fitAfterMoving() {
        refitForScreenChange()
        let id = noteContentController.hostingController.rootView.measurementID
        guard editor == nil, manualSize == nil, let measurement = measuredPreviewSize, measurement.id == id,
              measurement.size.width == frame.width, measurement.size.height > frame.height else { return }
        let previousHeight = frame.height
        resizeAutomatically(to: measurement.size)
        if frame.height > previousHeight { usesSavedFrame = false }
    }

    private func resize(to requestedSize: NSSize) {
        let targetFrame = DesktopNotePlacement.fittedFrame(size: requestedSize, anchoredTo: frame,
                                                            minimum: minSize, in: availableFrame)
        if targetFrame != frame { setFrame(targetFrame, display: true) }
    }

    private func updateResizeLimits() {
        let size = availableFrame.size
        let content = noteContentController.hostingController.rootView
        let width = min(size.width, max(Self.minimumResizeWidth, minimumToolbarWidth))
        let height = content.minimumHeight(at: width) + (editor?.additionalHeight ?? 0)
        minSize = NSSize(width: width, height: min(size.height, height))
        maxSize = size
    }

    @objc func willStartLiveResize() {
        updateResizeLimits()
        liveResizeStartSize = frame.size
    }

    @objc func didEndLiveResize() {
        if let liveResizeStartSize, liveResizeStartSize != frame.size {
            manualSize = frame.size
            if editor != nil { previewSizeBeforeEditing = frame.size }
            onPlacementChange?()
        }
        liveResizeStartSize = nil
    }
}
