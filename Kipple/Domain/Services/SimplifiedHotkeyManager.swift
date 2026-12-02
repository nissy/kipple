import Foundation
import AppKit
import Carbon

/// Simplified modern hotkey manager - manages a single global hotkey
@MainActor
final class SimplifiedHotkeyManager {
    // MARK: - Singleton

    @MainActor static let shared = SimplifiedHotkeyManager()

    // MARK: - Properties

    private var keyCode: UInt16 = 0
    private var modifiers: NSEvent.ModifierFlags = []
    private let defaults: UserDefaults
    private var globalEventMonitor: Any?
    private var localEventMonitor: Any?
    private var isEnabled: Bool = true
    private var suspended = false
    private var registrationFailed = false
    private var hotKeyRef: EventHotKeyRef?
    private var isHotKeyRegistered = false
    @MainActor private static var hotKeyEventHandler: EventHandlerRef?
    private static let hotKeySignature: OSType = 0x4B50484B // 'KPHK'
    private let isRunningTests: Bool

    // MARK: - Initialization

    private init(
        defaults: UserDefaults = .standard,
        isRunningTests: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    ) {
        self.isRunningTests = isRunningTests
        self.defaults = defaults
        loadSettings()
        setupNotificationObservers()
        startMonitoring()
    }

    // MARK: - Public Methods

    /// Set the hotkey configuration
    func setHotkey(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        saveSettings()

        // Restart monitoring with new hotkey
        stopMonitoring()
        startMonitoring()
    }

    var hasShortcutConflict: Bool {
        let shortcut = KeyCombination(keyCode: keyCode, modifiers: modifiers)
        return isEnabled && (registrationFailed || GlobalShortcutAction.history.conflicts(with: shortcut, in: defaults))
    }

    /// Apply a settings change together with its enabled state.
    func applyShortcut(_ shortcut: KeyCombination) -> Bool {
        guard !GlobalShortcutAction.history.conflicts(with: shortcut, in: defaults) else { return false }
        if isEnabled, isHotKeyRegistered, keyCode == shortcut.keyCode, modifiers == shortcut.modifiers { return true }
        var registration: EventHotKeyRef?
        if shortcut != .disabled && !isRunningTests {
            guard reserveHotKey(shortcut, into: &registration) == noErr else { return false }
        }
        stopMonitoring()
        keyCode = shortcut.keyCode
        modifiers = shortcut.modifiers
        isEnabled = shortcut != .disabled
        saveSettings()
        hotKeyRef = registration
        isHotKeyRegistered = registration != nil
        if suspended { stopMonitoring() } else if isRunningTests { startMonitoring() }
        return true
    }

    /// Refresh hotkey from settings
    func refreshHotkeys() {
        loadSettings()
        stopMonitoring()
        if isEnabled {
            startMonitoring()
        }
    }

    /// Get current hotkey configuration
    func getHotkey() -> (keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        return (keyCode, modifiers)
    }

    /// Enable or disable the hotkey
    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        saveEnabledSetting()

        if enabled {
            startMonitoring()
        } else {
            stopMonitoring()
        }
    }

    /// Check if hotkey is enabled
    func getEnabled() -> Bool {
        return isEnabled
    }

    /// Format hotkey as string (e.g., "⌃⌥M")
    func getHotkeyDescription() -> String {
        var description = ""

        if modifiers.contains(.control) {
            description += "⌃"
        }
        if modifiers.contains(.option) {
            description += "⌥"
        }
        if modifiers.contains(.command) {
            description += "⌘"
        }
        if modifiers.contains(.shift) {
            description += "⇧"
        }

        description += KeyCombination(keyCode: keyCode, modifiers: modifiers).keyName ?? "?"
        return description
    }

    // MARK: - Private Methods

    private func startMonitoring() {
        stopMonitoring()
        let shortcut = KeyCombination(keyCode: keyCode, modifiers: modifiers)
        guard !suspended, isEnabled, shortcut.canRegisterGlobally else { return }

        if isRunningTests {
            isHotKeyRegistered = true
        } else {
            let status = reserveHotKey(shortcut, into: &hotKeyRef)
            if status == noErr {
                isHotKeyRegistered = true
                return
            }
            if status == eventHotKeyExistsErr || status == eventHotKeyInvalidErr {
                registrationFailed = true
                return
            }
        }

        // Fall back to event monitors only when Carbon itself is unavailable.
        self.globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKeyEvent(event)
        }

        // Also add local monitor as fallback (works when app is active)
        self.localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            self.handleKeyEvent(event)
            // Return nil to consume the event if it matches our hotkey
            let eventKeyCode = event.keyCode
            let eventModifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if eventKeyCode == self.keyCode && eventModifiers == self.modifiers {
                return nil
            }
            return event
        }
    }

    private func stopMonitoring() {
        registrationFailed = false
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        isHotKeyRegistered = false
        if let monitor = globalEventMonitor {
            NSEvent.removeMonitor(monitor)
            globalEventMonitor = nil
        }
        if let monitor = localEventMonitor {
            NSEvent.removeMonitor(monitor)
            localEventMonitor = nil
        }
    }

    private func handleKeyEvent(_ event: NSEvent) {
        let eventKeyCode = event.keyCode
        let eventModifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if eventKeyCode == keyCode && eventModifiers == modifiers {
            SimplifiedHotkeyManager.scheduleToggleNotification()
        }
    }

    nonisolated private static func scheduleToggleNotification() {
        Task { @MainActor in
            let manager = SimplifiedHotkeyManager.shared
            guard manager.isEnabled else { return }
            NotificationCenter.default.post(
                name: NSNotification.Name("toggleMainWindow"),
                object: nil
            )
        }
    }

    @MainActor
    private func reserveHotKey(_ shortcut: KeyCombination, into registration: inout EventHotKeyRef?) -> OSStatus {
        guard installHotKeyHandlerIfNeeded() else { return OSStatus(eventInternalErr) }
        let id = EventHotKeyID(signature: Self.hotKeySignature, id: 1)
        return RegisterEventHotKey(
            UInt32(shortcut.keyCode), carbonFlags(from: shortcut.modifiers), id,
            GetEventDispatcherTarget(), UInt32(kEventHotKeyExclusive), &registration
        )
    }

    @MainActor
    private func installHotKeyHandlerIfNeeded() -> Bool {
        guard SimplifiedHotkeyManager.hotKeyEventHandler == nil else { return true }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            SimplifiedHotkeyManager.hotKeyEventCallback,
            1,
            &eventType,
            nil,
            &SimplifiedHotkeyManager.hotKeyEventHandler
        )

        if status != noErr {
            SimplifiedHotkeyManager.hotKeyEventHandler = nil
            return false
        }

        return true
    }

    private func carbonFlags(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        return carbon
    }

    private func handleCarbonHotKey(with identifier: UInt32) {
        guard identifier == 1 else { return }
        guard isHotKeyRegistered else { return }
        guard !modifiers.isEmpty else { return }
        SimplifiedHotkeyManager.scheduleToggleNotification()
    }

    private static func processCarbonHotKeyEvent(signature: OSType, identifier: UInt32) -> OSStatus {
        guard signature == SimplifiedHotkeyManager.hotKeySignature, identifier == 1 else {
            return OSStatus(eventNotHandledErr)
        }

        Task { @MainActor in
            SimplifiedHotkeyManager.shared.handleCarbonHotKey(with: identifier)
        }

        return noErr
    }

    private static let hotKeyEventCallback: EventHandlerUPP = { _, event, _ in
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            UInt32(kEventParamDirectObject),
            UInt32(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )

        guard status == noErr else {
            return OSStatus(eventNotHandledErr)
        }

        return SimplifiedHotkeyManager.processCarbonHotKeyEvent(
            signature: hotKeyID.signature,
            identifier: hotKeyID.id
        )
    }

    private func loadSettings() {
        let shortcut = GlobalShortcutAction.history.stored(in: defaults)
        keyCode = shortcut.keyCode
        modifiers = shortcut.modifiers
        isEnabled = !modifiers.isEmpty && GlobalShortcutAction.historyEnabled(in: defaults)
    }

    private func saveSettings() {
        // Use the same keys as HotkeyManager for compatibility
        defaults.set(Int(keyCode), forKey: "hotkeyKeyCode")
        defaults.set(Int(keyCode), forKey: "KippleHotkeyCode")
        defaults.set(modifiers.rawValue, forKey: "hotkeyModifierFlags")
        defaults.set(modifiers.rawValue, forKey: "KippleHotkeyModifiers")
        saveEnabledSetting()
    }

    private func saveEnabledSetting() {
        for key in ["enableHotkey", "KippleHotkeyEnabled"] where (defaults.object(forKey: key) as? Bool) != isEnabled {
            defaults.set(isEnabled, forKey: key)
        }
    }

    // MARK: - Notification Observers

    private func setupNotificationObservers() {
        // Listen for hotkey settings changes from UI
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleHotkeySettingsChanged),
            name: NSNotification.Name("HotkeySettingsChanged"),
            object: nil
        )

        // Listen for editor hotkey settings changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleHotkeySettingsChanged),
            name: NSNotification.Name("EditorHotkeySettingsChanged"),
            object: nil
        )

        // Suspend/resume during recording in UI to avoid event consumption
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSuspendRecording),
            name: NSNotification.Name("SuspendGlobalHotkeyCapture"),
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleResumeRecording),
            name: NSNotification.Name("ResumeGlobalHotkeyCapture"),
            object: nil
        )
    }

    @objc private func handleHotkeySettingsChanged() {
        // Reload settings from UserDefaults and re-register
        refreshHotkeys()
    }

    @objc private func handleSuspendRecording() {
        suspended = true
        stopMonitoring()
    }

    @objc private func handleResumeRecording() {
        suspended = false
        refreshHotkeys()
    }

    isolated deinit {
        stopMonitoring()
        NotificationCenter.default.removeObserver(self)
    }

    #if DEBUG
    static func makeForTesting(defaults: UserDefaults, isRunningTests: Bool = true) -> SimplifiedHotkeyManager {
        SimplifiedHotkeyManager(defaults: defaults, isRunningTests: isRunningTests)
    }

    func debug_processCarbonHotKeyEvent(signature: OSType, identifier: UInt32) -> OSStatus {
        SimplifiedHotkeyManager.processCarbonHotKeyEvent(signature: signature, identifier: identifier)
    }

    var debugIsHotKeyRegistered: Bool {
        isHotKeyRegistered
    }
    #endif
}
