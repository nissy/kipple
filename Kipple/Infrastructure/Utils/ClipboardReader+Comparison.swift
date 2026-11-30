import AppKit
import ApplicationServices

extension ClipboardReader {
    // Use the AX references only as immutable identities. Each lookup uses a fresh app element.
    struct ComparisonFocus: @unchecked Sendable, Equatable {
        let window: AXUIElement?
        let element: AXUIElement

        func matches(_ app: AXUIElement) -> Bool {
            window == ClipboardReader.accessibilityElement(kAXFocusedWindowAttribute, on: app)
                && element == ClipboardReader.accessibilityElement(kAXFocusedUIElementAttribute, on: app)
        }
    }

    struct ComparisonInput: Sendable {
        let text: String
        let bundleID: String?
        let webPageURL: URL?
        let windowBounds: CGRect?
        var listMarkers: Set<Character> = []
        var focus: ComparisonFocus?
        var windowTitle: String?

        var hasEmbeddedObjects: Bool { text.unicodeScalars.contains("\u{FFFC}") }

        func acceptsSource(of copy: Snapshot) -> Bool {
            if copy.hasSourceDeclaration, bundleID == nil || copy.source?.bundleID != bundleID { return false }
            if let webPageURL, let sourceURI = copy.sourceURI,
               URL(string: sourceURI, encodingInvalidCharacters: false) != webPageURL { return false }
            return true
        }

        func matches(_ copy: Snapshot) -> Bool {
            guard let copiedText = copy.text, !copiedText.isEmpty, acceptsSource(of: copy) else { return false }
            if copiedText == text { return true }
            guard !listMarkers.isEmpty, let webPageURL, let sourceURI = copy.sourceURI,
                  URL(string: sourceURI, encodingInvalidCharacters: false) == webPageURL else { return false }
            let selectedLines = text.split(whereSeparator: \.isNewline)
            let listBodies = selectedLines.map { line in
                let unindented = line.drop(while: \.isWhitespace)
                var body = line
                if let first = unindented.first, listMarkers.contains(first) {
                    body = unindented.dropFirst()
                    if body.first?.isWhitespace == true { body = body.dropFirst() }
                }
                // Some accessibility trees put a separate list marker at the end of the preceding line.
                if let last = body.last, listMarkers.contains(last), ClipboardReader.isPrivateUseMarker(last) {
                    body = body.dropLast()
                }
                return body
            }
            let selectedBodies = listBodies.filter { !$0.allSatisfy(\.isWhitespace) }
            let copiedBodies = copiedText
                .split(whereSeparator: \.isNewline)
                .filter { !$0.allSatisfy(\.isWhitespace) }
            return !selectedBodies.isEmpty && selectedBodies == copiedBodies
        }
    }

    static func comparisonInput(in target: NSRunningApplication, forDesktopNote: Bool = false) async -> ComparisonInput? {
        let processID = target.processIdentifier
        let bundleID = target.bundleIdentifier
        let input = await Task.detached(priority: .userInitiated) { () -> ComparisonInput? in
            let app = AXUIElementCreateApplication(processID)
            AXUIElementSetMessagingTimeout(app, 0.10)
            let window = accessibilityElement(kAXFocusedWindowAttribute, on: app)
            guard let focused = accessibilityElement(kAXFocusedUIElementAttribute, on: app) else { return nil }
            let selection = selectedText(on: focused)
            guard selection?.isEmpty != true else { return nil }
            if selection == nil {
                // File selections can also return plain text when copied. Only fall back for text views.
                let role = accessibilityValue(kAXRoleAttribute, on: focused) as? String
                guard forDesktopNote, let role, [kAXTextAreaRole, kAXTextFieldRole, "AXWebArea"].contains(role)
                else { return nil }
            }
            let text = selection ?? ""
            let focus = ComparisonFocus(window: window, element: focused)
            let decorations = forDesktopNote ? [] : listDecorations(in: text, on: focused)
            let url = decorations.isEmpty ? webPageURL(on: focused) : enclosingPageURL(on: focused)
            let bounds = window.flatMap { windowBounds(on: $0) }
            let title = window.flatMap { accessibilityValue(kAXTitleAttribute, on: $0) as? String }
            guard focus.matches(app) else { return nil }
            return ComparisonInput(
                text: text, bundleID: bundleID, webPageURL: url, windowBounds: bounds,
                listMarkers: decorations, focus: focus, windowTitle: title
            )
        }.value
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == processID else { return nil }
        return input
    }

    static func comparisonFocusIsCurrent(_ input: ComparisonInput, processID: pid_t) async -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == processID,
              let focus = input.focus else { return false }
        let matches = await Task.detached(priority: .userInitiated) {
            let app = AXUIElementCreateApplication(processID)
            AXUIElementSetMessagingTimeout(app, 0.10)
            return focus.matches(app)
        }.value
        return matches && NSWorkspace.shared.frontmostApplication?.processIdentifier == processID
    }

    private nonisolated static func listDecorations(in text: String, on element: AXUIElement) -> Set<Character> {
        let candidates = Set(text.filter { "•◦▪".contains($0) || isPrivateUseMarker($0) })
        guard !candidates.isEmpty, let range = selectedRange(on: element) else { return [] }
        let start = selectionAncestors(of: AXTextMarkerRangeCopyStartMarker(range), on: element)
        let end = selectionAncestors(of: AXTextMarkerRangeCopyEndMarker(range), on: element)
        guard let list = start.first(where: {
            end.contains($0) && accessibilityValue(kAXRoleAttribute, on: $0) as? String == kAXListRole
        }) else { return [] }
        var markers = candidates.filter { !isPrivateUseMarker($0) }
        guard markers != candidates else { return markers }

        // Only consider a private-use glyph when the list exposes it as a separate accessibility node.
        let deadline = ProcessInfo.processInfo.systemUptime + 0.10
        var pending = [list]
        var visited = 0
        while let node = pending.popLast(), visited < 96, ProcessInfo.processInfo.systemUptime < deadline {
            visited += 1
            guard let children = accessibilityChildren(of: node) else { return [] }
            pending.append(contentsOf: children)
            if children.isEmpty, let value = accessibilityValue(kAXValueAttribute, on: node) as? String,
               value.count == 1, let glyph = value.first, candidates.contains(glyph), isPrivateUseMarker(glyph) {
                markers.insert(glyph)
            }
        }
        return markers
    }

    private nonisolated static func isPrivateUseMarker(_ character: Character) -> Bool {
        character.unicodeScalars.count == 1 && character.unicodeScalars.first?.properties.generalCategory == .privateUse
    }

    private nonisolated static func enclosingPageURL(on element: AXUIElement) -> URL? {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.10
        var current: AXUIElement? = element
        for _ in 0..<32 {
            guard let node = current, ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            if let url = webPageURL(on: node) { return url }
            current = accessibilityElement(kAXParentAttribute, on: node)
        }
        return nil
    }

    private nonisolated static func windowBounds(on element: AXUIElement) -> CGRect? {
        guard let position = accessibilityValue(kAXPositionAttribute, on: element),
              let size = accessibilityValue(kAXSizeAttribute, on: element),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &dimensions),
              dimensions.width > 0, dimensions.height > 0 else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }
}
