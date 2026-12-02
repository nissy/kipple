@testable import Kipple
import AppKit
import SwiftUI
import XCTest

@MainActor
final class CategoryManagerWindowCoordinatorTests: XCTestCase {
    func testWindowTitleFollowsAppLanguageWhileOpenAndWhenReopened() throws {
        let settings = AppSettings.shared
        let previous = settings.appLanguage
        let coordinator = CategoryManagerWindowCoordinator.shared
        defer {
            coordinator.close()
            settings.appLanguage = previous
        }
        settings.appLanguage = .japanese
        coordinator.open()
        let window = try XCTUnwrap(NSApp.windows.first {
            $0.isVisible && $0.contentViewController is NSHostingController<CategoryManagerView>
        })
        XCTAssertEqual(window.title, settings.localizedString("Manage Categories"))
        settings.appLanguage = .english
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(window.title, "Manage Categories")
        settings.appLanguage = .japanese
        coordinator.open()
        XCTAssertEqual(window.title, settings.localizedString("Manage Categories"))
    }

    func testCategoryRenamePreservesPreviousNameWhenBlank() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        let store = UserCategoryStore(defaults: defaults)
        store.add(name: "Original", iconSystemName: "tag", id: id)
        store.rename(id: id, to: "  New name  ")
        store.rename(id: id, to: "  \n")
        XCTAssertEqual(UserCategoryStore(defaults: defaults).category(id: id)?.name, "New name")

        let blank = UserCategory(id: id, name: "   ", iconSystemName: "star", isFilterEnabled: false)
        defaults.set(try JSONEncoder().encode([blank]), forKey: "userCategories.v1")
        let restored = try XCTUnwrap(UserCategoryStore(defaults: defaults).category(id: id))
        XCTAssertEqual(restored.name, AppSettings.shared.localizedString("Untitled category"))
        XCTAssertEqual(restored.iconSystemName, "star")
        XCTAssertFalse(restored.isFilterEnabled)
    }

    func testEditingCategoryNameCommitsOnReturnAndRestoresBlankDraftOnTab() throws {
        let store = UserCategoryStore.shared
        let id = UUID()
        let name = "Rename test"
        store.add(name: name, iconSystemName: "tag", id: id)
        defer { store.remove(id: id) }
        let coordinator = CategoryManagerWindowCoordinator.shared
        coordinator.open()
        defer { coordinator.close() }
        let window = try XCTUnwrap(NSApp.windows.first {
            $0.isVisible && $0.contentViewController is NSHostingController<CategoryManagerView>
        })
        let content = try XCTUnwrap(window.contentView)
        let field = try categoryNameField(named: name, in: content)

        func enter(_ text: String, command: Selector) throws {
            XCTAssertTrue(window.makeFirstResponder(field))
            let editor = try XCTUnwrap(field.currentEditor())
            editor.selectAll(nil)
            editor.insertText(text)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            editor.doCommand(by: command)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        }

        try enter("  New category name  ", command: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(store.category(id: id)?.name, "New category name")
        try enter("   ", command: #selector(NSResponder.insertTab(_:)))
        XCTAssertEqual(field.stringValue, "New category name")
        XCTAssertEqual(UserCategoryStore(defaults: .standard).category(id: id)?.name, "New category name")

        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        editor.selectAll(nil)
        editor.insertText("Final name")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        window.performClose(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertEqual(UserCategoryStore(defaults: .standard).category(id: id)?.name, "Final name")
    }

    private func categoryNameField(named name: String, in content: NSView) throws -> NSTextField {
        func subviews<T: NSView>(_ view: NSView, of type: T.Type) -> [T] {
            (view as? T).map { [$0] } ?? view.subviews.flatMap { subviews($0, of: type) }
        }
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            if let field = subviews(content, of: NSTextField.self).first(where: { $0.stringValue == name }) {
                return field
            }
            for table in subviews(content, of: NSTableView.self) where table.numberOfRows > 0 {
                table.scrollRowToVisible(table.numberOfRows - 1)
            }
        } while ContinuousClock.now < deadline
        throw NSError(domain: "CategoryManagerTests", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Could not find the name field for " + name
        ])
    }

    func testPositionPlacesWindowToRightWhenSpaceAvailable() throws {
        guard let screen = NSScreen.main else {
            throw XCTSkip("No screen available")
        }

        let anchorFrame = NSRect(x: screen.visibleFrame.midX - 200, y: screen.visibleFrame.midY - 150, width: 300, height: 200)
        let anchorWindow = NSWindow(contentRect: anchorFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        anchorWindow.setFrame(anchorFrame, display: false)

        let windowFrame = NSRect(x: 0, y: 0, width: 240, height: 220)
        let testWindow = NSWindow(contentRect: windowFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        testWindow.setFrame(windowFrame, display: false)

        let expected = expectedPosition(anchorFrame: anchorFrame, windowSize: windowFrame.size, screenFrame: screen.visibleFrame)

        CategoryManagerWindowCoordinator.shared.test_position(window: testWindow, near: anchorWindow)

        XCTAssertEqual(testWindow.frame.origin.x, expected.x, accuracy: 0.5)
        XCTAssertEqual(testWindow.frame.origin.y, expected.y, accuracy: 0.5)
    }

    func testPositionMovesWindowToLeftWhenSpaceUnavailable() throws {
        guard let screen = NSScreen.main else {
            throw XCTSkip("No screen available")
        }

        let anchorWidth: CGFloat = 320
        let anchorFrame = NSRect(
            x: screen.visibleFrame.maxX - anchorWidth - 4,
            y: screen.visibleFrame.midY - 150,
            width: anchorWidth,
            height: 240
        )
        let anchorWindow = NSWindow(contentRect: anchorFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        anchorWindow.setFrame(anchorFrame, display: false)

        let windowFrame = NSRect(x: 0, y: 0, width: 280, height: 260)
        let testWindow = NSWindow(contentRect: windowFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        testWindow.setFrame(windowFrame, display: false)

        let expected = expectedPosition(anchorFrame: anchorFrame, windowSize: windowFrame.size, screenFrame: screen.visibleFrame)

        CategoryManagerWindowCoordinator.shared.test_position(window: testWindow, near: anchorWindow)

        XCTAssertEqual(testWindow.frame.origin.x, expected.x, accuracy: 0.5)
        XCTAssertEqual(testWindow.frame.origin.y, expected.y, accuracy: 0.5)
        XCTAssertLessThan(testWindow.frame.origin.x, anchorFrame.minX)
    }

    // MARK: - Helpers

    private func expectedPosition(anchorFrame: NSRect, windowSize: NSSize, screenFrame: NSRect) -> NSPoint {
        var targetOrigin = NSPoint(
            x: anchorFrame.maxX + 16,
            y: anchorFrame.maxY - windowSize.height
        )

        if targetOrigin.x + windowSize.width > screenFrame.maxX {
            targetOrigin.x = anchorFrame.minX - windowSize.width - 16
        }

        targetOrigin.x = max(screenFrame.minX, min(targetOrigin.x, screenFrame.maxX - windowSize.width))
        targetOrigin.y = max(screenFrame.minY, min(targetOrigin.y, screenFrame.maxY - windowSize.height))
        return targetOrigin
    }
}
