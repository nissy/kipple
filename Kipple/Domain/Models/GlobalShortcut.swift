import AppKit
import Carbon

struct KeyCombination: Equatable {
    let keyCode: UInt16
    let modifiers: NSEvent.ModifierFlags

    static let globalModifiers: NSEvent.ModifierFlags = [.command, .control, .option]

    var canRegisterGlobally: Bool {
        guard !modifiers.isDisjoint(with: Self.globalModifiers) else { return false }
        let flags = modifiers.intersection([.command, .control, .option, .shift])
        return flags != .command || ![kVK_ANSI_C, kVK_ANSI_X, kVK_ANSI_V].contains(Int(keyCode))
    }

    static let disabled = KeyCombination(keyCode: 0, modifiers: [])

    static func fromPreferences(key: Any, flags: Any) -> Self {
        guard let code = (key as? Int).flatMap(UInt16.init(exactly:)), let raw = flags as? UInt else {
            return .disabled
        }
        let modifiers = NSEvent.ModifierFlags(rawValue: raw).intersection([.command, .control, .option, .shift])
        let shortcut = Self(keyCode: code, modifiers: modifiers)
        return shortcut.canRegisterGlobally ? shortcut : .disabled
    }

    var displayName: String {
        guard self != .disabled else { return "" }
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + (keyName ?? "[\(keyCode)]")
    }

    var keyName: String? { Self.keyNames[keyCode] }

    private static let keyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
        8: "C", 9: "V", 10: "§", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
        16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "Return", 37: "L",
        38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`",
        51: "⌫", 53: "⎋", 64: "F17", 65: "Keypad .", 67: "Keypad *", 69: "Keypad +",
        71: "Clear", 72: "Volume Up", 73: "Volume Down", 74: "Mute", 75: "Keypad /", 76: "Enter",
        78: "Keypad -", 79: "F18", 80: "F19", 81: "Keypad =", 82: "Keypad 0", 83: "Keypad 1",
        84: "Keypad 2", 85: "Keypad 3", 86: "Keypad 4", 87: "Keypad 5", 88: "Keypad 6", 89: "Keypad 7",
        90: "F20", 91: "Keypad 8", 92: "Keypad 9", 93: "¥", 94: "_", 95: "Keypad ,", 96: "F5",
        97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 102: "英数", 103: "F11", 104: "かな",
        105: "F13", 106: "F16", 107: "F14", 109: "F10", 110: "Menu", 111: "F12", 113: "F15",
        114: "Help", 115: "Home", 116: "Page Up", 117: "⌦", 118: "F4", 119: "End", 120: "F2",
        121: "Page Down", 122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑"
    ]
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
        if self == .paste, key == nil { return initialShortcut }
        let defaultFlags = self == .paste ? 0 : initialShortcut.modifiers.rawValue
        return .fromPreferences(key: key ?? Int(initialShortcut.keyCode), flags: flags ?? defaultFlags)
    }

    static func historyEnabled(in defaults: UserDefaults) -> Bool {
        (defaults.object(forKey: "enableHotkey") ?? defaults.object(forKey: "KippleHotkeyEnabled")) as? Bool ?? true
    }

    static func isAssigned(_ candidate: KeyCombination, in defaults: UserDefaults, excluding excluded: Self? = nil) -> Bool {
        allCases.contains { action in
            action != excluded && (action != .history || historyEnabled(in: defaults))
                && action.stored(in: defaults) == candidate
        }
    }

    func conflicts(with candidate: KeyCombination, in defaults: UserDefaults) -> Bool {
        guard candidate != .disabled else { return false }
        guard candidate.canRegisterGlobally else { return true }
        // Recording releases the Carbon registrations, so compare the configured shortcuts.
        if Self.isAssigned(candidate, in: defaults, excluding: self) { return true }
        if stored(in: defaults) == candidate && (self != .history || Self.historyEnabled(in: defaults)) { return false }
        return AppSettings.EditorHotkey.allCases.contains { $0.stored(in: defaults) == candidate }
    }
}
