import AppKit
import SwiftUI
import XCTest
@testable import Kipple

@MainActor
final class MainWindowResizeHandleTests: XCTestCase {
    private let initial = NSRect(x: -2_000, y: -2_000, width: 480, height: 640)

    func testDraggingInsideAndOutsideEveryEdgeAndCornerResizesOnlyTheGrabbedSides() throws {
        let window = makeWindow()
        defer { window.close() }
        window.setFrame(initial, display: false)
        let panel = try glassFrame(in: window)
        for horizontal in -1...1 {
            for vertical in -1...1 where horizontal != 0 || vertical != 0 {
                let inside: CGFloat = horizontal != 0 && vertical != 0 ? 19 : 11
                for gap in [-11, inside] {
                    window.setFrame(initial, display: false)
                    let point = NSPoint(
                        x: panel.midX + CGFloat(horizontal) * (panel.width / 2 - gap),
                        y: panel.midY + CGFloat(vertical) * (panel.height / 2 - gap)
                    )
                    try drag(window, at: point, by: NSPoint(x: 20 * horizontal, y: 20 * vertical))
                    XCTAssertEqual(window.frame.minX, initial.minX + CGFloat(min(0, 20 * horizontal)))
                    XCTAssertEqual(window.frame.maxX, initial.maxX + CGFloat(max(0, 20 * horizontal)))
                    XCTAssertEqual(window.frame.minY, initial.minY + CGFloat(min(0, 20 * vertical)))
                    XCTAssertEqual(window.frame.maxY, initial.maxY + CGFloat(max(0, 20 * vertical)))
                }
            }
        }
    }

    func testSavedPanelSizeMatchesVisibleGlassWithRoomForExteriorHandles() throws {
        let window = makeWindow()
        defer { window.close() }
        let savedSize = NSSize(width: 450, height: 630)
        window.setContentSize(MainGlassWindow.frameSize(forPanelSize: savedSize))
        let glass = try glassFrame(in: window)
        XCTAssertEqual(glass.size, savedSize)
        XCTAssertEqual(window.panelFrame, window.convertToScreen(glass))
        XCTAssertEqual(glass.minX, 12)
        XCTAssertEqual(glass.minY, 12)
    }

    func testMinimumAndMaximumSizeKeepTheOppositeCornerFixed() throws {
        let window = makeWindow()
        defer { window.close() }
        for delta in [1_000, -1_000] {
            window.setFrame(initial, display: false)
            try drag(window, at: NSPoint(x: 13, y: 13), by: NSPoint(x: delta, y: delta))
            XCTAssertEqual(window.frame.size, delta > 0 ? window.minSize : window.maxSize)
            XCTAssertEqual(window.frame.maxX, initial.maxX)
            XCTAssertEqual(window.frame.maxY, initial.maxY)
        }
        let content = try XCTUnwrap(window.contentView)
        content.layoutSubtreeIfNeeded()
        let panel = try glassFrame(in: window)
        XCTAssertFalse(content.hitTest(NSPoint(x: panel.midX, y: panel.maxY - 23))
            is MainWindowResizeHandle)
    }

    private func glassFrame(in window: NSWindow) throws -> NSRect {
        let content = try XCTUnwrap(window.contentView)
        content.layoutSubtreeIfNeeded()
        return try XCTUnwrap(content.subviews.first { $0 is NSGlassEffectView }).frame
    }

    private func makeWindow() -> MainGlassWindow {
        let window = MainGlassWindow(contentViewController: KippleGlassContentController(rootView: Color.clear))
        window.styleMask = [.borderless, .resizable]
        window.isReleasedWhenClosed = false
        window.minSize = MainGlassWindow.frameSize(forPanelSize: KippleGlassMetrics.mainWindowMinimumSize)
        window.maxSize = MainGlassWindow.frameSize(forPanelSize: KippleGlassMetrics.mainWindowMaximumSize)
        return window
    }

    private func drag(_ window: NSWindow, at point: NSPoint, by delta: NSPoint) throws {
        let content = try XCTUnwrap(window.contentView)
        content.layoutSubtreeIfNeeded()
        let handle = try XCTUnwrap(content.hitTest(point) as? MainWindowResizeHandle)
        func event(_ type: NSEvent.EventType, at location: NSPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
        }
        handle.mouseDown(with: try event(.leftMouseDown, at: point))
        let end = NSPoint(x: point.x + delta.x, y: point.y + delta.y)
        handle.mouseDragged(with: try event(.leftMouseDragged, at: end))
        handle.mouseUp(with: try event(.leftMouseUp, at: end))
    }
}
