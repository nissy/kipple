import AppKit
import libxml2

enum DesktopNoteDisplayMode: Codable, Equatable {
    case plainText
    case markdown
    case richText(Set<DesktopNoteFormattedText.Format>)

    static let menuFormats: [Self] = [.plainText, .markdown, .richText([.html]), .richText([.rtf]), .richText([.rtfd])]

    var label: String {
        switch self {
        case .plainText: "Plain text"
        case .markdown: "Markdown"
        case .richText(let formats): DesktopNoteFormattedText.Format.label(for: formats)
        }
    }

    var richFormats: Set<DesktopNoteFormattedText.Format>? {
        if case .richText(let formats) = self { return formats }
        return nil
    }
}

@MainActor
enum DesktopNoteFormattedText {
    struct Request: Equatable {
        let source: ClipboardRichText
        let baseURL: URL?
        let font: NSFont
        var formats = Set(Format.allCases)
    }

    enum Format: String, CaseIterable, Codable {
        case rtfd = "RTFD"
        case rtf = "RTF"
        case html = "HTML"

        var pasteboardType: NSPasteboard.PasteboardType {
            switch self {
            case .rtfd: .rtfd
            case .rtf: .rtf
            case .html: .html
            }
        }

        static func label(for formats: Set<Self>) -> String {
            allCases.filter { formats.contains($0) }.map(\.rawValue).joined(separator: " · ")
        }
    }

    struct Part {
        enum Content {
            case native(NSAttributedString)
            case html(markup: String, fallback: String)
        }

        var content: Content
        var formats: Set<Format>

        var nativeText: NSAttributedString? {
            if case .native(let text) = content { return text }
            return nil
        }
    }

    struct Document {
        var parts: [Part]
        private(set) var pendingHTMLChecks: Set<Int>

        var formats: Set<Format> { Set(parts.flatMap(\.formats)) }
        var nativeText: NSAttributedString? { parts.count == 1 ? parts.first?.nativeText : nil }

        init(parts: [Part]) {
            self.parts = parts
            pendingHTMLChecks = Set(parts.indices.filter { parts[$0].formats.contains(.html) })
        }

        mutating func checkHTML(at index: Int, isVisible: Bool, font: NSFont) {
            if isVisible {
                pendingHTMLChecks.remove(index)
                return
            }
            guard parts.indices.contains(index), case .html(_, let fallback) = parts[index].content else { return }
            pendingHTMLChecks.remove(index)
            parts[index] = Part(content: .native(NSAttributedString(string: fallback, attributes: [.font: font])), formats: [])
        }
    }

    static func read(_ request: Request) async -> Document? {
        var parts: [Part] = []
        var native = NSMutableAttributedString(string: "")
        var formats = Set<Format>()
        for item in request.source.items {
            guard !Task.isCancelled else { return nil }
            let plain = item[NSPasteboard.PasteboardType.string.rawValue].flatMap { String(data: $0, encoding: .utf8) }
            if let (text, format) = readNative(item, formats: request.formats) {
                append(text, to: native)
                formats.insert(format)
            } else if request.formats.contains(.html), let data = item[NSPasteboard.PasteboardType.html.rawValue],
                      let markup = await Task.detached(priority: .userInitiated, operation: {
                          DesktopNoteHTML.prepare(data)
                      }).value {
                appendNativePart(native, formats: formats, to: &parts)
                native = NSMutableAttributedString(string: "")
                formats = []
                parts.append(Part(content: .html(markup: markup, fallback: plain ?? ""), formats: [.html]))
            } else if let plain {
                append(NSAttributedString(string: plain, attributes: [.font: request.font]), to: native)
            } else {
                return nil
            }
        }
        guard !Task.isCancelled else { return nil }
        appendNativePart(native, formats: formats, to: &parts)
        let document = Document(parts: parts)
        return document.formats.isEmpty ? nil : document
    }

    private static func appendNativePart(
        _ native: NSMutableAttributedString, formats: Set<Format>, to parts: inout [Part]
    ) {
        guard native.length > 0 else { return }
        adaptDefaultTextColor(in: native)
        useReadOnlyImageCells(in: native)
        parts.append(Part(content: .native(native), formats: formats))
    }

    private static func append(_ text: NSAttributedString, to document: NSMutableAttributedString) {
        if document.length > 0 { document.append(NSAttributedString(string: "\n")) }
        document.append(text)
    }

    private static func readNative(_ item: [String: Data], formats: Set<Format>) -> (NSAttributedString, Format)? {
        for format in [Format.rtfd, .rtf] where formats.contains(format) {
            let documentType: NSAttributedString.DocumentType = format == .rtfd ? .rtfd : .rtf
            if let data = item[format.pasteboardType.rawValue], let text = try? NSAttributedString(
                data: data, options: [.documentType: documentType], documentAttributes: nil
            ), hasVisibleContent(text) {
                return (text, format)
            }
        }
        return nil
    }

    private static func hasVisibleContent(_ text: NSAttributedString) -> Bool {
        text.string.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted) != nil
    }

    private static func useReadOnlyImageCells(in document: NSAttributedString) {
        let range = NSRange(location: 0, length: document.length)
        document.enumerateAttribute(.attachment, in: range) { value, _, _ in
            guard let attachment = value as? NSTextAttachment,
                  let image = (attachment.attachmentCell as? NSCell)?.image else { return }
            // File-backed image cells can overlay the Markup control even in a read-only text view.
            attachment.attachmentCell = DesktopNoteImageCell(imageCell: image)
        }
    }

    private static func adaptDefaultTextColor(in document: NSMutableAttributedString) {
        let entireDocument = NSRange(location: 0, length: document.length)
        document.enumerateAttributes(in: entireDocument) { attributes, range, _ in
            guard attributes[.backgroundColor] == nil else { return }
            let color = (attributes[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB)
            // Unadorned black or white text needs to follow the note's appearance.
            if attributes[.foregroundColor] == nil || color == NSColor.black.usingColorSpace(.sRGB)
                || color == NSColor.white.usingColorSpace(.sRGB) {
                document.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
            }
        }
    }
}

private final class DesktopNoteImageCell: NSTextAttachmentCell {
    override func cellFrame(
        for textContainer: NSTextContainer,
        proposedLineFragment lineFragment: NSRect,
        glyphPosition position: NSPoint,
        characterIndex: Int
    ) -> NSRect {
        let frame = super.cellFrame(
            for: textContainer, proposedLineFragment: lineFragment, glyphPosition: position, characterIndex: characterIndex
        )
        // TextKit clamps the frame's width to the line. Adjust its height by the same ratio.
        let fullWidth = cellSize.width
        guard frame.width > 0, frame.width < fullWidth else { return frame }
        let scale = frame.width / fullWidth
        return NSRect(x: frame.minX, y: frame.minY * scale, width: frame.width, height: frame.height * scale)
    }

    override func draw(withFrame frame: NSRect, in controlView: NSView?) {
        image?.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

private enum DesktopNoteHTML {
    private static let removedElements: Set<String> = [
        "applet", "base", "embed", "frame", "frameset", "iframe", "link", "meta",
        "noscript", "object", "script", "template", "audio", "video", "source", "track"
    ]
    private static let embeddedImagePrefixes = [
        "data:image/png;base64,", "data:image/jpeg;base64,", "data:image/gif;base64,", "data:image/webp;base64,"
    ]

    static func prepare(_ data: Data) -> String? {
        guard let count = Int32(exactly: data.count), count > 0 else { return nil }
        let isUTF8 = !data.contains(0) && String(data: data, encoding: .utf8) != nil
        let options = Int32(HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue)
        let document = data.withUnsafeBytes { bytes in
            htmlReadMemory(bytes.bindMemory(to: CChar.self).baseAddress, count, nil, isUTF8 ? "UTF-8" : nil, options)
        }
        guard let document else { return nil }
        defer { xmlFreeDoc(document) }
        guard let root = xmlDocGetRootElement(document), clean(root.pointee.children, inBody: false),
              let buffer = xmlBufferCreate() else { return nil }
        defer { xmlBufferFree(buffer) }
        guard htmlNodeDump(buffer, document, root) >= 0, let content = xmlBufferContent(buffer) else { return nil }
        return String(cString: content)
    }

    private static func clean(_ first: xmlNodePtr?, inBody: Bool) -> Bool {
        var hasContent = false
        var current = first
        while let node = current {
            current = node.pointee.next
            if node.pointee.type == XML_TEXT_NODE, inBody, let text = node.pointee.content {
                hasContent = hasContent || !String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            } else if node.pointee.type == XML_ELEMENT_NODE, let name = node.pointee.name {
                hasContent = cleanElement(node, named: String(cString: name), inBody: inBody) || hasContent
            }
        }
        return hasContent
    }

    private static func cleanElement(_ node: xmlNodePtr, named name: String, inBody: Bool) -> Bool {
        if removedElements.contains(name) {
            xmlUnlinkNode(node)
            xmlFreeNode(node)
            return false
        }
        xmlUnsetProp(node, "contenteditable")
        if ["input", "button", "textarea", "select"].contains(name) { xmlSetProp(node, "disabled", "") }
        if name == "img" {
            xmlUnsetProp(node, "srcset")
            let src = attribute("src", on: node)?.prefix(32).lowercased() ?? ""
            if embeddedImagePrefixes.contains(where: { src.hasPrefix($0) }) { return inBody }
            let alt = attribute("alt", on: node) ?? ""
            if let text = xmlNewText(alt) {
                xmlReplaceNode(node, text)
                xmlFreeNode(node)
            }
            return inBody && !alt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let containsText = clean(node.pointee.children, inBody: (inBody || name == "body") && name != "style")
        return containsText || (inBody && ["hr", "svg", "math"].contains(name))
    }

    private static func attribute(_ name: String, on node: xmlNodePtr) -> String? {
        guard let value = xmlHasProp(node, name)?.pointee.children?.pointee.content else { return nil }
        return String(cString: value)
    }
}
