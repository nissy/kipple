//
//  TextCaptureHotkeyManagerTests.swift
//  KippleTests
//
//  Created by Kipple on 2025/10/09.
//

import XCTest
@testable import Kipple
import AppKit
import Carbon

@MainActor
final class TextCaptureHotkeyManagerTests: XCTestCase {
    private var manager: TextCaptureHotkeyManager!

    override func setUp() async throws {
        try await super.setUp()
        manager = TextCaptureHotkeyManager { true }
        manager.onHotkeyTriggered = nil
        _ = manager.applyHotKey(keyCode: 0, modifiers: [])
        UserDefaults.standard.removeObject(forKey: TextCaptureHotkeyManager.keyCodeDefaultsKey)
        UserDefaults.standard.removeObject(forKey: TextCaptureHotkeyManager.modifierDefaultsKey)
    }

    override func tearDown() async throws {
        manager.onHotkeyTriggered = nil
        _ = manager.applyHotKey(keyCode: 0, modifiers: [])
        manager = nil
        try await super.tearDown()
    }

    func testPermissionReleasesAndRestoresSystemRegistration() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = UInt16(kVK_F18)
        let flags: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        defaults.set(Int(key), forKey: TextCaptureHotkeyManager.keyCodeDefaultsKey)
        defaults.set(Int(flags.rawValue), forKey: TextCaptureHotkeyManager.modifierDefaultsKey)
        var granted = false
        let manager = TextCaptureHotkeyManager(defaults: defaults, permissionCheck: { granted }, isRunningTests: false)
        func canReserve() -> Bool {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(key), UInt32(controlKey | optionKey | cmdKey | shiftKey),
                EventHotKeyID(signature: 0x51545255, id: 1), GetEventDispatcherTarget(),
                UInt32(kEventHotKeyExclusive), &ref
            )
            if let ref { UnregisterEventHotKey(ref) }
            return status == noErr
        }
        var triggers = 0
        manager.onHotkeyTriggered = { triggers += 1 }
        XCTAssertTrue(canReserve())
        granted = true
        manager.refreshMonitoring()
        XCTAssertFalse(canReserve())
        XCTAssertEqual(manager.debug_processCarbonHotKeyEvent(signature: 0x4B505443, identifier: 1), noErr)
        XCTAssertEqual(triggers, 1)
        granted = false
        XCTAssertEqual(manager.debug_processCarbonHotKeyEvent(signature: 0x4B505443, identifier: 1), noErr)
        XCTAssertEqual(triggers, 1)
        XCTAssertTrue(canReserve())
        XCTAssertEqual(manager.currentHotkey?.keyCode, key)
        XCTAssertTrue(manager.applyHotKey(keyCode: 0, modifiers: []))
        granted = true
        manager.refreshMonitoring()
        XCTAssertTrue(canReserve())
        XCTAssertNil(manager.currentHotkey)
    }

    func testTextCaptureHotkeyTriggersHandler() throws {
        let expectation = expectation(description: "Hotkey triggered")

        manager.onHotkeyTriggered = {
            expectation.fulfill()
        }

        XCTAssertTrue(manager.applyHotKey(keyCode: 17, modifiers: [.command, .shift]))
        manager.handleTestEvent(keyCode: 17, modifiers: [.command, .shift])

        wait(for: [expectation], timeout: 1.0)
    }

    func testDisabledHotkeyDoesNotTrigger() throws {
        manager.onHotkeyTriggered = {
            XCTFail("Hotkey should be disabled")
        }

        XCTAssertTrue(manager.applyHotKey(keyCode: 0, modifiers: []))
        manager.handleTestEvent(keyCode: 17, modifiers: [.command, .shift])
    }

    func testHotkeyDoesNotPostMainWindowToggle() throws {
        let inverted = expectation(description: "Main window toggle should not fire")
        inverted.isInverted = true

        let observer = NotificationCenter.default.addObserver(
            forName: NSNotification.Name("toggleMainWindow"),
            object: nil,
            queue: .main
        ) { _ in
            inverted.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        manager.onHotkeyTriggered = {}
        XCTAssertTrue(manager.applyHotKey(keyCode: 17, modifiers: [.command, .shift]))
        manager.handleTestEvent(keyCode: 17, modifiers: [.command, .shift])

        wait(for: [inverted], timeout: 0.5)
    }

    func testHotkeyPersistsToUserDefaults() throws {
        XCTAssertTrue(manager.applyHotKey(keyCode: 18, modifiers: [.command]))
        XCTAssertEqual(UserDefaults.standard.integer(forKey: TextCaptureHotkeyManager.keyCodeDefaultsKey), 18)
        XCTAssertEqual(
            UserDefaults.standard.integer(forKey: TextCaptureHotkeyManager.modifierDefaultsKey),
            Int(NSEvent.ModifierFlags.command.rawValue)
        )
    }

    func testCaptureKeepsModifiedAWhenAnotherGlobalShortcutIsRequested() throws {
        let history = SimplifiedHotkeyManager.shared
        let previous = history.getHotkey()
        let wasEnabled = history.getEnabled()
        defer {
            history.setHotkey(keyCode: previous.keyCode, modifiers: previous.modifiers)
            history.setEnabled(wasEnabled)
        }
        history.setHotkey(keyCode: 40, modifiers: [.control, .option])
        history.setEnabled(true)
        XCTAssertTrue(manager.applyHotKey(keyCode: 0, modifiers: [.control, .shift]))
        XCTAssertFalse(manager.applyHotKey(keyCode: 40, modifiers: [.control, .option]))
        XCTAssertEqual(manager.currentHotkey?.keyCode, 0)
        let triggered = expectation(description: "The retained A shortcut triggers screen capture")
        manager.onHotkeyTriggered = { triggered.fulfill() }
        manager.handleTestEvent(keyCode: 0, modifiers: [.control, .shift])
        wait(for: [triggered], timeout: 1)
    }

    func testCurrentHotkeyReflectsAppliedCombination() throws {
        XCTAssertTrue(manager.applyHotKey(keyCode: 17, modifiers: [.command, .shift]))
        let current = manager.currentHotkey
        XCTAssertNotNil(current)
        XCTAssertEqual(current?.keyCode, 17)
        XCTAssertEqual(current?.modifiers, NSEvent.ModifierFlags([.command, .shift]))
    }

    func testDisablingHotkeyClearsCurrentCombination() throws {
        XCTAssertTrue(manager.applyHotKey(keyCode: 17, modifiers: [.command, .shift]))
        XCTAssertTrue(manager.applyHotKey(keyCode: 0, modifiers: []))
        XCTAssertNil(manager.currentHotkey)
    }

    func testCarbonHandlerIgnoresForeignSignature() throws {
        let inverted = expectation(description: "Foreign signature should not trigger")
        inverted.isInverted = true

        manager.onHotkeyTriggered = {
            inverted.fulfill()
        }

        XCTAssertTrue(manager.applyHotKey(keyCode: 17, modifiers: [.command, .shift]))
        let status = manager.debug_processCarbonHotKeyEvent(signature: 0x4B50484B, identifier: 1) // 'KPHK'
        XCTAssertEqual(status, OSStatus(eventNotHandledErr))

        wait(for: [inverted], timeout: 0.1)
    }

    func testCarbonHandlerTriggersForOwnSignature() throws {
        let expectation = expectation(description: "Text capture hotkey triggered via Carbon handler")

        manager.onHotkeyTriggered = {
            expectation.fulfill()
        }

        XCTAssertTrue(manager.applyHotKey(keyCode: 17, modifiers: [.command, .shift]))
        let status = manager.debug_processCarbonHotKeyEvent(signature: 0x4B505443, identifier: 1) // 'KPTC'
        XCTAssertEqual(status, noErr)

        wait(for: [expectation], timeout: 0.5)
    }

    func testSuspendNotificationPreventsCarbonTrigger() async throws {
        let inverted = expectation(description: "Suspended hotkey should not trigger")
        inverted.isInverted = true

        manager.onHotkeyTriggered = {
            inverted.fulfill()
        }

        XCTAssertTrue(manager.applyHotKey(keyCode: 17, modifiers: [.command, .shift]))
        NotificationCenter.default.post(
            name: NSNotification.Name("SuspendGlobalHotkeyCapture"),
            object: nil
        )
        defer { NotificationCenter.default.post(name: Notification.Name("ResumeGlobalHotkeyCapture"), object: nil) }
        try await Task.sleep(nanoseconds: 20_000_000)

        let status = manager.debug_processCarbonHotKeyEvent(signature: 0x4B505443, identifier: 1) // 'KPTC'
        XCTAssertEqual(status, noErr)

        await fulfillment(of: [inverted], timeout: 0.1)
    }

    func testResumeNotificationRestoresCarbonTrigger() async throws {
        let expectation = expectation(description: "Resumed hotkey should trigger")

        manager.onHotkeyTriggered = {
            expectation.fulfill()
        }

        XCTAssertTrue(manager.applyHotKey(keyCode: 17, modifiers: [.command, .shift]))
        NotificationCenter.default.post(
            name: NSNotification.Name("SuspendGlobalHotkeyCapture"),
            object: nil
        )
        try await Task.sleep(nanoseconds: 20_000_000)
        NotificationCenter.default.post(
            name: NSNotification.Name("ResumeGlobalHotkeyCapture"),
            object: nil
        )
        try await Task.sleep(nanoseconds: 20_000_000)

        let status = manager.debug_processCarbonHotKeyEvent(signature: 0x4B505443, identifier: 1) // 'KPTC'
        XCTAssertEqual(status, noErr)

        await fulfillment(of: [expectation], timeout: 0.5)
    }
}
