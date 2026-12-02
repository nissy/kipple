import AppKit
import Carbon

struct KeyCombination: Equatable {
    let keyCode: UInt16
    let modifiers: NSEvent.ModifierFlags

    static let disabled = KeyCombination(keyCode: 0, modifiers: [])
}

enum GlobalShortcutAction: String, CaseIterable {
    case history = "hotkey"
    case capture = "textCaptureHotkey"
    case paste = "plainTextPasteHotkey"
    case comparison = "textComparisonHotkey"
    case desktopNote = "desktopNoteHotkey"

    var keyCodeKey: String { rawValue + "KeyCode" }
    var modifiersKey: String { rawValue + "ModifierFlags" }

    private var initialShortcut: KeyCombination {
        switch self {
        case .history: KeyCombination(keyCode: UInt16(kVK_ANSI_M), modifiers: [.control, .option])
        case .capture: KeyCombination(keyCode: UInt16(kVK_ANSI_C), modifiers: [.control, .shift])
        case .paste: KeyCombination(keyCode: UInt16(kVK_ANSI_V), modifiers: [.command, .shift])
        case .comparison, .desktopNote: .disabled
        }
    }

    func stored(in defaults: UserDefaults) -> KeyCombination {
        let key = defaults.object(forKey: keyCodeKey)
            ?? (self == .history ? defaults.object(forKey: "KippleHotkeyCode") : nil)
        let flags = defaults.object(forKey: modifiersKey)
            ?? (self == .history ? defaults.object(forKey: "KippleHotkeyModifiers") : nil)
        let fallback = initialShortcut
        if self == .paste {
            guard let rawKey = key as? Int, let keyCode = UInt16(exactly: rawKey) else { return fallback }
            let rawFlags = defaults.integer(forKey: modifiersKey)
            guard let flags = UInt(exactly: rawFlags) else { return fallback }
            let modifiers = NSEvent.ModifierFlags(rawValue: flags).intersection([.control, .option, .shift, .command])
            return KeyCombination(keyCode: keyCode, modifiers: modifiers)
        }
        let keyCode = (key as? Int).flatMap(UInt16.init(exactly:)) ?? fallback.keyCode
        let modifiers = (flags as? UInt).map(NSEvent.ModifierFlags.init(rawValue:)) ?? fallback.modifiers
        return KeyCombination(keyCode: keyCode, modifiers: modifiers)
    }

    static func historyEnabled(in defaults: UserDefaults) -> Bool {
        (defaults.object(forKey: "enableHotkey") ?? defaults.object(forKey: "KippleHotkeyEnabled")) as? Bool ?? true
    }

    func conflicts(with candidate: KeyCombination, in defaults: UserDefaults) -> Bool {
        guard !candidate.modifiers.isEmpty else { return false }
        // Recording releases the Carbon registrations, so compare the configured shortcuts.
        return Self.allCases.contains { action in
            action != self && (action != .history || Self.historyEnabled(in: defaults))
                && action.stored(in: defaults) == candidate
        }
    }
}
