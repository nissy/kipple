import AppKit

/// Original text representations, kept separately from Kipple's display text.
struct ClipboardRichText: Codable, Equatable, Sendable {
    let text: String
    let items: [[String: Data]]

    private static let supportedTypes: [NSPasteboard.PasteboardType] = [.rtf, .rtfd, .html]
    private static let rasterTypes: [NSPasteboard.PasteboardType] = [.png, .tiff]

    static func hasRasterImage(in item: [String: Data]) -> Bool {
        rasterTypes.contains { item[$0.rawValue]?.isEmpty == false }
    }

    @MainActor
    init?(pasteboard: NSPasteboard, text: String? = nil) {
        guard let text = text ?? pasteboard.string(forType: .string),
              let entries = pasteboard.pasteboardItems else { return nil }
        var items: [[String: Data]] = []
        var hasFormatting = false
        for entry in entries {
            let plainText = entry.string(forType: .string)
            var data: [String: Data] = [:]
            if let plainText { data[NSPasteboard.PasteboardType.string.rawValue] = Data(plainText.utf8) }
            // Images copied as a separate item may have no plain-text representation of their own.
            let types = plainText?.isEmpty == false ? Self.supportedTypes : Self.supportedTypes + Self.rasterTypes
            for type in types {
                if let value = entry.data(forType: type) {
                    data[type.rawValue] = value
                    hasFormatting = true
                }
            }
            guard !data.isEmpty else { return nil }
            items.append(data)
        }
        guard hasFormatting else { return nil }
        self.text = text
        self.items = items
    }

    @MainActor
    static func write(
        _ item: ClipItem, to pasteboard: NSPasteboard, shouldWrite: () -> Bool = { true }
    ) -> Int {
        let entries: [NSPasteboardItem]
        if let richText = item.richText, richText.text == item.content, !richText.items.isEmpty {
            entries = richText.items.map { data in
                let entry = NSPasteboardItem()
                for type in supportedTypes + rasterTypes + [.string] {
                    if let value = data[type.rawValue] { entry.setData(value, forType: type) }
                }
                return entry
            }
        } else {
            let entry = NSPasteboardItem()
            guard entry.setString(item.content, forType: .string) else { return -1 }
            entries = [entry]
        }
        // Preparing rich representations may be expensive; recheck ownership immediately before writing.
        guard shouldWrite() else { return -1 }
        pasteboard.clearContents()
        return pasteboard.writeObjects(entries) ? pasteboard.changeCount : -1
    }
}
