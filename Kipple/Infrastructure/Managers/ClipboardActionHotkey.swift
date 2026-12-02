import AppKit
import Carbon
import Combine

@MainActor
final class ClipboardActionHotkey: ObservableObject {
    enum Action: String {
        case textComparison, desktopNote

        var signature: OSType {
            switch self {
            case .textComparison: 0x4B504446 // KPDF
            case .desktopNote: 0x4B504E54 // KPNT
            }
        }
    }

    typealias Shortcut = KeyCombination

    enum ConfigurationError: Equatable {
        case modifierRequired, unavailable
    }

    static let comparison = ClipboardActionHotkey(action: .textComparison)
    static let desktopNote = ClipboardActionHotkey(action: .desktopNote)

    @Published private(set) var shortcut: Shortcut
    @Published private(set) var registrationFailed = false
    var onTrigger: (() -> Void)?

    private let action: Action
    private let shortcutAction: GlobalShortcutAction
    private let defaults: UserDefaults
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var identifier: UInt32 = 0
    private var suspended = false
    private var observers: [NSObjectProtocol] = []

    init(action: Action, defaults: UserDefaults = .standard) {
        self.action = action
        self.defaults = defaults
        shortcutAction = action == .textComparison ? .comparison : .desktopNote
        let stored = shortcutAction.stored(in: defaults)
        shortcut = stored.modifiers.isEmpty ? .disabled : stored
        observe("SuspendGlobalHotkeyCapture") {
            $0.suspended = true
            $0.unregister()
        }
        observe("ResumeGlobalHotkeyCapture") {
            $0.suspended = false
            $0.register()
        }
    }

    func register() {
        guard onTrigger != nil, !suspended, hotKey == nil, shortcut != .disabled else { return }
        registrationFailed = conflicts(with: shortcut) || !register(shortcut)
    }

    func apply(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> ConfigurationError? {
        let candidate = Shortcut(keyCode: keyCode, modifiers: modifiers)
        if candidate == .disabled {
            unregister()
        } else {
            guard !modifiers.isDisjoint(with: [.command, .control, .option]) else { return .modifierRequired }
            guard !conflicts(with: candidate) else { return .unavailable }
            guard candidate == shortcut && hotKey != nil || register(candidate) else { return .unavailable }
        }
        shortcut = candidate
        defaults.set(Int(candidate.keyCode), forKey: shortcutAction.keyCodeKey)
        defaults.set(Int(candidate.modifiers.rawValue), forKey: shortcutAction.modifiersKey)
        registrationFailed = false
        if suspended { unregister() }
        return nil
    }

    private func conflicts(with candidate: Shortcut) -> Bool {
        if candidate.modifiers == .command, [kVK_ANSI_C, kVK_ANSI_X, kVK_ANSI_V].contains(Int(candidate.keyCode)) {
            return true
        }
        return shortcutAction.conflicts(with: candidate, in: defaults)
    }

    private func register(_ shortcut: Shortcut) -> Bool {
        guard installHandler() else { return false }
        var carbonModifiers: UInt32 = 0
        if shortcut.modifiers.contains(.command) { carbonModifiers |= UInt32(cmdKey) }
        if shortcut.modifiers.contains(.control) { carbonModifiers |= UInt32(controlKey) }
        if shortcut.modifiers.contains(.option) { carbonModifiers |= UInt32(optionKey) }
        if shortcut.modifiers.contains(.shift) { carbonModifiers |= UInt32(shiftKey) }
        let nextID = identifier &+ 1
        var registration: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(shortcut.keyCode), carbonModifiers, EventHotKeyID(signature: action.signature, id: nextID),
            GetEventDispatcherTarget(), UInt32(kEventHotKeyExclusive), &registration
        )
        guard status == noErr, let registration else { return false }
        unregister()
        hotKey = registration
        identifier = nextID
        return true
    }

    private func installHandler() -> Bool {
        guard handler == nil else { return true }
        // As with plain-text paste, wait for the shortcut key to be released before sending a copy command.
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        let callback: EventHandlerUPP = { _, event, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, UInt32(kEventParamDirectObject), UInt32(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard status == noErr else { return status }
            return MainActor.assumeIsolated {
                let hotkey = Unmanaged<ClipboardActionHotkey>.fromOpaque(context).takeUnretainedValue()
                guard id.signature == hotkey.action.signature, id.id == hotkey.identifier,
                      hotkey.hotKey != nil, !hotkey.suspended else { return OSStatus(eventNotHandledErr) }
                hotkey.onTrigger?()
                return noErr
            }
        }
        return InstallEventHandler(
            GetEventDispatcherTarget(), callback, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler
        ) == noErr
    }

    private func observe(_ name: String, action: @escaping @MainActor (ClipboardActionHotkey) -> Void) {
        observers.append(NotificationCenter.default.addObserver(
            forName: Notification.Name(name), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        })
    }

    private func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }

    isolated deinit {
        unregister()
        if let handler { RemoveEventHandler(handler) }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}
