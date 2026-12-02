//
//  ClipItem.swift
//  Kipple
//
//  Created by Kipple on 2025/06/28.
//

import Foundation
import AppKit

enum ClipItemKind: String, Codable {
    case text
    case image
    case file
    case url
}

enum ClipItemCategory: String, CaseIterable {
    case all = "All"
    case url = "URL"

    var localizedName: String {
        NSLocalizedString(rawValue, comment: "Clip item category name")
    }

    var icon: String {
        switch self {
        case .all:
            return "tag"
        case .url:
            return "link"
        }
    }
}

struct HistoryRowPreview: Identifiable, Equatable, Sendable {
    let id: UUID
    let text: String
    let title: String?
    var categoryIDs: Set<UUID>
    let isActionable: Bool

    static func displayText(from content: String) -> (text: String, isLengthLimited: Bool) {
        // Leave enough text for a single line at the widest panel and smallest history font.
        var remaining = 512
        let prefix = content.prefix { character in
            guard remaining > 0, !character.isNewline else { return false }
            remaining -= 1
            return true
        }
        guard prefix.endIndex != content.endIndex else { return (content, false) }
        return (String(prefix) + "…", !content[prefix.endIndex].isNewline)
    }

    static func firstLine(from content: String) -> String {
        guard let newline = content.rangeOfCharacter(from: .newlines) else { return content }
        return String(content[..<newline.lowerBound]) + "…"
    }
}

struct ClipItem: Identifiable, Codable, Equatable {
    var id: UUID
    private(set) var content: String
    var timestamp: Date
    private(set) var kind: ClipItemKind
    private(set) var sourceApp: String?
    private(set) var windowTitle: String?
    private(set) var bundleIdentifier: String?
    private(set) var processID: Int32?
    let isFromEditor: Bool?
    var metadata: ClipMetadata?
    var richText: ClipboardRichText?
    // Legacy single category, retained for reading existing history.
    var userCategoryId: UUID?
    
    // パフォーマンス最適化用の静的フォーマッタ
    @MainActor
    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
    
    @MainActor
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()
    
    // Computed properties
    var fullContent: String {
        content
    }
    
    var displayContent: String {
        let maxLength = 50
        guard content.count > maxLength else {
            return content
        }
        // prefix は効率的なので問題ないが、早期リターンで無駄な処理を削減
        return String(content.prefix(maxLength)) + "…"
    }
    
    var characterCount: Int {
        content.count
    }
    
    @MainActor
    var timeAgo: String? {
        copiedAt.map { Self.relativeDateFormatter.localizedString(for: $0, relativeTo: Date()) }
    }
    
    @MainActor
    var formattedTimestamp: String? {
        copiedAt.map { Self.timestampFormatter.string(from: $0) }
    }
    
    var category: ClipItemCategory {
        return CategoryClassifier.shared.classify(content: content, isFromEditor: isFromEditor ?? false)
    }

    // The storage timestamp also orders history and drives retention for older records.
    var copiedAt: Date? { metadata?.removedFields?.contains(.copiedAt) == true ? nil : timestamp }

    mutating func removeDetails(_ fields: Set<ClipDetailField>) {
        guard !fields.isEmpty else { return }
        var details = metadata ?? ClipMetadata()
        details.removedFields = fields.union(details.removedFields ?? [])
        if fields.contains(.sourceApp) {
            sourceApp = nil
            bundleIdentifier = nil
            processID = nil
        }
        if fields.contains(.windowTitle) { windowTitle = nil }
        if fields.contains(.sourceLink) { details.sourceURI = nil }
        if fields.contains(.registeredAt) { details.createdAt = nil }
        metadata = details
    }

    mutating func inheritDetails(from previous: ClipItem) {
        metadata = (metadata ?? ClipMetadata()).inheritingDetails(from: previous.metadata)
        removeDetails((metadata?.removedFields ?? []).union(previous.metadata?.removedFields ?? []))
    }

    func replacingContent(with content: String) -> ClipItem {
        guard content != self.content else { return self }
        var item = self
        item.content = content
        item.kind = item.category == .url ? .url : .text
        item.richText = nil
        return item
    }
    
    init(
        content: String,
        kind: ClipItemKind = .text,
        sourceApp: String? = nil,
        windowTitle: String? = nil,
        bundleIdentifier: String? = nil,
        processID: Int32? = nil,
        isFromEditor: Bool = false,
        userCategoryId: UUID? = nil,
        metadata: ClipMetadata? = nil,
        richText: ClipboardRichText? = nil
    ) {
        self.id = UUID()
        self.content = content
        self.timestamp = Date()
        self.kind = kind
        self.sourceApp = sourceApp
        self.windowTitle = windowTitle
        self.bundleIdentifier = bundleIdentifier
        self.processID = processID
        self.isFromEditor = isFromEditor
        self.userCategoryId = userCategoryId
        self.metadata = metadata ?? ClipMetadata(createdAt: timestamp, source: isFromEditor ? .editor : .clipboard)
        self.richText = richText
    }
    
    init(
        id: UUID,
        content: String,
        timestamp: Date,
        kind: ClipItemKind,
        sourceApp: String?,
        windowTitle: String?,
        bundleIdentifier: String?,
        processID: Int32?,
        isFromEditor: Bool?,
        userCategoryId: UUID? = nil,
        metadata: ClipMetadata? = nil,
        richText: ClipboardRichText? = nil
    ) {
        self.id = id
        self.content = content
        self.timestamp = timestamp
        self.kind = kind
        self.sourceApp = sourceApp
        self.windowTitle = windowTitle
        self.bundleIdentifier = bundleIdentifier
        self.processID = processID
        self.isFromEditor = isFromEditor
        self.userCategoryId = userCategoryId
        self.metadata = metadata
        self.richText = richText
    }
    
    static func == (lhs: ClipItem, rhs: ClipItem) -> Bool {
        lhs.id == rhs.id &&
        lhs.content == rhs.content &&
        lhs.timestamp == rhs.timestamp &&
        lhs.kind == rhs.kind &&
        lhs.sourceApp == rhs.sourceApp &&
        lhs.windowTitle == rhs.windowTitle &&
        lhs.bundleIdentifier == rhs.bundleIdentifier &&
        lhs.processID == rhs.processID &&
        lhs.isFromEditor == rhs.isFromEditor &&
        lhs.userCategoryId == rhs.userCategoryId &&
        lhs.metadata == rhs.metadata &&
        lhs.richText == rhs.richText
    }
    
    // 行数を計算
    var lineCount: Int {
        content.components(separatedBy: .newlines).count
    }
    
    // アクション可能かどうか（テキストかつURIスキーム判定のみ）
    var isActionable: Bool {
        Self.resolveURISchemeURL(content) != nil
    }
    
    // アクションタイトル
    var actionTitle: String? {
        if let scheme = Self.resolveURISchemeURL(content)?.scheme?.uppercased() {
            return String(
                format: NSLocalizedString(
                    "Open %@",
                    comment: "Open action title with URI scheme"
                ),
                scheme
            )
        }
        return nil
    }
    
    // アクションを実行（URIスキームのみ）
    func performAction() {
        guard let uri = Self.resolveURISchemeURL(content) else { return }
        NSWorkspace.shared.open(uri)
    }

    // 最初に解釈可能なURIスキームURLを返す（mailto自動付与はしない）
    private static func resolveURISchemeURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // スキーム付きのみ判定（先頭にスキームがないものは対象外）
        guard trimmed.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil else {
            return nil
        }

        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased() else {
            return nil
        }

        // スキーム別の最低限検証
        switch scheme {
        case "http", "https", "ftp":
            guard let host = url.host, !host.isEmpty else { return nil }
        case "mailto":
            // mailto:foo@example.com のようにローカル部を含む必要がある
            let address = URLComponents(url: url, resolvingAgainstBaseURL: false)?.path ?? ""
            guard address.contains("@"), address.split(separator: "@").count == 2 else { return nil }
        default:
            break
        }

        // ハンドラが登録されていないカスタムスキームは弾く。
        if NSWorkspace.shared.urlForApplication(toOpen: url) == nil {
            return nil
        }

        return url
    }
}
