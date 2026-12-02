//
//  TextCaptureHotkeyManager.swift
//  Kipple
//
//  Created by Kipple on 2025/10/09.
//

import AppKit
import Carbon
import Combine

@MainActor
final class TextCaptureHotkeyManager: ObservableObject {
    static let shared = TextCaptureHotkeyManager()

    static let keyCodeDefaultsKey = GlobalShortcutAction.capture.keyCodeKey
    static let modifierDefaultsKey = GlobalShortcutAction.capture.modifiersKey

    private static let hotKeySignature: OSType = 0x4B505443 // 'KPTC'
    private var hotKeyEventHandler: EventHandlerRef?

    private let isRunningTests: Bool
    private let defaults: UserDefaults
    @Published private(set) var hasPermission: Bool
    @Published private(set) var registrationFailed = false
    private let permissionCheck: () -> Bool
    private var suspended = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private var currentKeyCode: UInt16 = 0
    private var currentModifiers: NSEvent.ModifierFlags = []
    private var hotKeyRef: EventHotKeyRef?
    private var isHotKeyRegistered = false
    var onHotkeyTriggered: (() -> Void)?

    var currentHotkey: (keyCode: UInt16, modifiers: NSEvent.ModifierFlags)? {
        guard !currentModifiers.isEmpty else { return nil }
        return (currentKeyCode, currentModifiers)
    }

    init(
        defaults: UserDefaults = .standard,
        permissionCheck: @escaping () -> Bool = CGPreflightScreenCaptureAccess,
        isRunningTests: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    ) {
        self.defaults = defaults
        self.permissionCheck = permissionCheck
        self.hasPermission = permissionCheck()
        self.isRunningTests = isRunningTests
        loadInitialHotkey()
        setupNotificationObservers()
    }

    @discardableResult
    func applyHotKey(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        let candidate = KeyCombination(keyCode: keyCode, modifiers: modifiers)
        guard !GlobalShortcutAction.capture.conflicts(with: candidate, in: defaults) else { return false }
        let previous = currentHotkey
        stopMonitoring()
        currentKeyCode = keyCode
        currentModifiers = modifiers

        guard startMonitoring() else {
            currentKeyCode = previous?.keyCode ?? 0
            currentModifiers = previous?.modifiers ?? []
            refreshMonitoring()
            return false
        }
        if registrationFailed { registrationFailed = false }
        if suspended { stopMonitoring() }
        defaults.set(Int(keyCode), forKey: Self.keyCodeDefaultsKey)
        defaults.set(Int(modifiers.rawValue), forKey: Self.modifierDefaultsKey)
        return true
    }

    private func startMonitoring() -> Bool {
        guard !currentModifiers.isEmpty, checkPermission() else {
            return true
        }

        if isRunningTests {
            isHotKeyRegistered = true
            return true
        }

        guard installHotKeyHandlerIfNeeded() else {
            Logger.shared.error("Text capture hotkey handler could not be installed.")
            return false
        }

        let identifier = EventHotKeyID(signature: Self.hotKeySignature, id: 1)
        var newHotKeyRef: EventHotKeyRef?
        let carbonFlags = carbonFlags(from: currentModifiers)
        let status = RegisterEventHotKey(
            UInt32(currentKeyCode),
            carbonFlags,
            identifier,
            GetEventDispatcherTarget(),
            UInt32(kEventHotKeyExclusive),
            &newHotKeyRef
        )

        guard status == noErr, let registeredRef = newHotKeyRef else {
            if status != noErr {
                Logger.shared.error("Text capture hotkey registration failed with status \(status).")
            } else {
                Logger.shared.error("Text capture hotkey registration returned no reference.")
            }
            return false
        }

        hotKeyRef = registeredRef
        isHotKeyRegistered = true
        return true
    }

    private func stopMonitoring() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        isHotKeyRegistered = false
    }

    private func loadInitialHotkey() {
        let shortcut = GlobalShortcutAction.capture.stored(in: defaults)
        if defaults.object(forKey: Self.keyCodeDefaultsKey) == nil {
            defaults.set(Int(shortcut.keyCode), forKey: Self.keyCodeDefaultsKey)
        }
        if defaults.object(forKey: Self.modifierDefaultsKey) == nil {
            defaults.set(Int(shortcut.modifiers.rawValue), forKey: Self.modifierDefaultsKey)
        }
        currentKeyCode = shortcut.keyCode
        currentModifiers = shortcut.modifiers
        refreshMonitoring()
    }

    private func installHotKeyHandlerIfNeeded() -> Bool {
        if hotKeyEventHandler != nil {
            return true
        }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            TextCaptureHotkeyManager.hotKeyEventCallback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &hotKeyEventHandler
        )

        if status != noErr {
            hotKeyEventHandler = nil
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

    private func checkPermission() -> Bool {
        let granted = permissionCheck()
        if hasPermission != granted { hasPermission = granted }
        return granted
    }

    func refreshMonitoring() {
        let failed: Bool
        if !checkPermission() || suspended || currentModifiers.isEmpty {
            stopMonitoring()
            failed = false
        } else {
            let shortcut = KeyCombination(keyCode: currentKeyCode, modifiers: currentModifiers)
            if GlobalShortcutAction.capture.conflicts(with: shortcut, in: defaults) {
                stopMonitoring()
                failed = true
            } else {
                failed = !isHotKeyRegistered && !startMonitoring()
            }
        }
        if registrationFailed != failed { registrationFailed = failed }
    }

    private func setupNotificationObservers() {
        observe(Notification.Name("SuspendGlobalHotkeyCapture")) {
            $0.suspended = true
            $0.stopMonitoring()
        }
        observe(Notification.Name("ResumeGlobalHotkeyCapture")) {
            $0.suspended = false
            $0.refreshMonitoring()
        }
        observe(NSApplication.didBecomeActiveNotification) { $0.refreshMonitoring() }
        observe(NSWorkspace.didActivateApplicationNotification, center: NSWorkspace.shared.notificationCenter) {
            $0.refreshMonitoring()
        }
    }

    private func observe(
        _ name: Notification.Name,
        center: NotificationCenter = .default,
        action: @escaping @MainActor (TextCaptureHotkeyManager) -> Void
    ) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        observers.append((center, observer))
    }

    private func processCarbonHotKeyEvent(signature: OSType, identifier: UInt32) -> OSStatus {
        guard signature == Self.hotKeySignature, identifier == 1 else { return OSStatus(eventNotHandledErr) }
        guard checkPermission() else {
            stopMonitoring()
            return noErr
        }
        if isHotKeyRegistered { onHotkeyTriggered?() }
        return noErr
    }

    private static let hotKeyEventCallback: EventHandlerUPP = { _, event, context in
        guard let context else { return OSStatus(eventNotHandledErr) }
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

        let manager = Unmanaged<TextCaptureHotkeyManager>.fromOpaque(context).takeUnretainedValue()
        return MainActor.assumeIsolated {
            manager.processCarbonHotKeyEvent(signature: hotKeyID.signature, identifier: hotKeyID.id)
        }
    }

    isolated deinit {
        stopMonitoring()
        if let hotKeyEventHandler { RemoveEventHandler(hotKeyEventHandler) }
        for (center, observer) in observers { center.removeObserver(observer) }
    }

    #if DEBUG
    func debug_processCarbonHotKeyEvent(signature: OSType, identifier: UInt32) -> OSStatus {
        processCarbonHotKeyEvent(signature: signature, identifier: identifier)
    }
    #endif

    #if DEBUG
    func handleTestEvent(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        guard isRunningTests else { return }
        if keyCode == currentKeyCode, modifiers == currentModifiers {
            _ = processCarbonHotKeyEvent(signature: Self.hotKeySignature, identifier: 1)
        }
    }
    #endif
}
