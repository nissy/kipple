import Foundation
import cmark_gfm
import cmark_gfm_extensions

struct DesktopNoteMarkdown {
    let html: String
    let visibleText: String
    let hasRemoteImages: Bool

    private static let registerExtensions: Void = cmark_gfm_core_extensions_ensure_registered()

    init?(source: String, baseURL: URL?, forced: Bool = false) {
        _ = Self.registerExtensions
        guard let parser = cmark_parser_new(CMARK_OPT_DEFAULT) else { return nil }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "tasklist"] {
            cmark_parser_attach_syntax_extension(parser, cmark_find_syntax_extension(name))
        }
        source.withCString { cmark_parser_feed(parser, $0, source.utf8.count) }
        guard let document = cmark_parser_finish(parser) else { return nil }
        defer { cmark_node_free(document) }
        let summary = Self.summarize(document, baseURL: baseURL)
        guard summary.hasFormatting || (forced && !summary.text.isEmpty) else { return nil }
        Self.renderRawBlocksAsText(summary.rawBlocks)
        guard let rendered = cmark_render_html(
            document, CMARK_OPT_DEFAULT, cmark_parser_get_syntax_extensions(parser)
        ) else { return nil }
        defer { free(rendered) }
        html = String(cString: rendered)
        visibleText = summary.text
        hasRemoteImages = summary.hasRemoteImages
    }

    private struct Summary {
        var hasFormatting = false
        var text = ""
        var hasRemoteImages = false
        var rawBlocks: [UnsafeMutablePointer<cmark_node>] = []
    }

    private static func renderRawBlocksAsText(_ blocks: [UnsafeMutablePointer<cmark_node>]) {
        // cmark's safe HTML renderer omits raw blocks. Render their complete source as escaped preformatted text.
        for block in blocks {
            guard let literal = cmark_node_get_literal(block), let replacement = cmark_node_new(CMARK_NODE_CODE_BLOCK)
            else { continue }
            if cmark_node_set_literal(replacement, literal) != 0, cmark_node_replace(block, replacement) != 0 {
                cmark_node_free(block)
            } else {
                cmark_node_free(replacement)
            }
        }
    }

    private static func summarize(_ document: UnsafeMutablePointer<cmark_node>, baseURL: URL?) -> Summary {
        var summary = Summary()
        guard let iterator = cmark_iter_new(document) else { return summary }
        defer { cmark_iter_free(iterator) }
        var event = cmark_iter_next(iterator)
        while event != CMARK_EVENT_DONE {
            if event == CMARK_EVENT_ENTER, let node = cmark_iter_get_node(iterator) {
                record(node, in: &summary, baseURL: baseURL)
            }
            event = cmark_iter_next(iterator)
        }
        return summary
    }

    private static func record(_ node: UnsafeMutablePointer<cmark_node>, in summary: inout Summary, baseURL: URL?) {
        let kind = cmark_node_get_type(node)
        let name = String(cString: cmark_node_get_type_string(node))
        switch kind {
        case CMARK_NODE_LIST:
            let secondItem = cmark_node_next(cmark_node_first_child(node))
            if cmark_node_get_list_type(node) == CMARK_BULLET_LIST || secondItem != nil {
                summary.hasFormatting = true
            }
        case CMARK_NODE_HEADING, CMARK_NODE_THEMATIC_BREAK, CMARK_NODE_BLOCK_QUOTE, CMARK_NODE_CODE_BLOCK,
             CMARK_NODE_CODE, CMARK_NODE_EMPH, CMARK_NODE_STRONG, CMARK_NODE_LINK, CMARK_NODE_IMAGE:
            summary.hasFormatting = true
        case CMARK_NODE_HTML_BLOCK:
            summary.rawBlocks.append(node)
        default:
            if ["table", "strikethrough", "tasklist"].contains(name) { summary.hasFormatting = true }
        }
        if [CMARK_NODE_HEADING, CMARK_NODE_PARAGRAPH, CMARK_NODE_CODE_BLOCK, CMARK_NODE_HTML_BLOCK].contains(kind)
            || name == "table_row" {
            if !summary.text.isEmpty { summary.text += "\n" }
        }
        if name == "table_cell", !summary.text.isEmpty { summary.text += "    " }
        if let literal = cmark_node_get_literal(node),
           [CMARK_NODE_TEXT, CMARK_NODE_CODE, CMARK_NODE_CODE_BLOCK, CMARK_NODE_HTML_BLOCK].contains(kind) {
            summary.text += String(cString: literal)
        }
        if [CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK].contains(kind) { summary.text += "\n" }
        if kind == CMARK_NODE_IMAGE, let raw = cmark_node_get_url(node),
           let url = URL(string: String(cString: raw), relativeTo: baseURL)?.absoluteURL,
           let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil {
            summary.hasRemoteImages = true
            cmark_node_set_url(node, url.absoluteString)
        }
    }
}
