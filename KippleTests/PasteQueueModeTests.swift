//
//  PasteQueueModeTests.swift
//  KippleTests
//
//  Created by Kipple on 2025/10/17.
//

import XCTest
import AppKit
import Combine
@testable import Kipple

@MainActor
final class PasteQueueModeTests: XCTestCase {
    private var viewModel: MainViewModel!
    private var mockService: MockClipboardService!
    private var pasteMonitor: MockPasteCommandMonitor!
    private let postedNoteIDs = CurrentValueSubject<Set<UUID>, Never>([])

    override func setUp() async throws {
        try await super.setUp()
        mockService = MockClipboardService()
        pasteMonitor = MockPasteCommandMonitor()
        viewModel = MainViewModel(
            clipboardService: mockService,
            postedDesktopNoteIDs: postedNoteIDs.eraseToAnyPublisher(),
            pasteMonitor: pasteMonitor
        )
        mockService.history = (0..<5).map { index in
            ClipItem(content: "Item \(index)")
        }
        viewModel.loadHistory()
        viewModel.onQueuePasteRequested = { [weak viewModel, weak mockService] in
            guard let item = viewModel?.nextQueuedItem() else { return }
            mockService?.recopyFromHistory(item)
            viewModel?.didSendQueuedPaste(item)
        }
    }

    override func tearDown() async throws {
        viewModel = nil
        mockService = nil
        pasteMonitor = nil
        try await super.tearDown()
    }

    func testEnqueueAddsItemsInOrder() {
        let items = Array(mockService.history.prefix(2))

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.last)

        XCTAssertEqual(viewModel.pasteMode, .queueOnce)
        XCTAssertEqual(viewModel.pasteQueue, items.map(\.id))
        XCTAssertEqual(viewModel.queueBadge(for: items[0]), 1)
        XCTAssertEqual(viewModel.queueBadge(for: items[1]), 2)
    }

    func testPlainTextPasteAdvancesQueueExactlyOnce() async {
        let items = Array(mockService.history.prefix(2))
        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.last)
        viewModel.didSendQueuedPaste(items[0])
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(viewModel.pasteQueue, [items[1].id])
        XCTAssertEqual(mockService.currentClipboardContent, items[0].content)
    }

    func testUnrelatedPlainTextPasteDoesNotAdvanceQueue() async {
        let items = Array(mockService.history.prefix(2))
        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.last)
        viewModel.didSendQueuedPaste(ClipItem(content: "External clipboard"))
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(viewModel.pasteQueue, items.map(\.id))
    }

    func testEnqueueIgnoresDuplicatesAndAppends() {
        let items = Array(mockService.history.prefix(3))
        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: [items[0], items[1]], anchor: items[1])
        viewModel.queueSelection(items: [items[1], items[2]], anchor: items[2])

        XCTAssertEqual(viewModel.pasteQueue.count, 3)
        XCTAssertEqual(viewModel.pasteQueue, [items[0].id, items[1].id, items[2].id])
        XCTAssertEqual(viewModel.queueBadge(for: items[2]), 3)
    }

    func testHandleQueueSelectionWithShiftSelectsRange() {
        let items = Array(mockService.history.prefix(4))

        viewModel.toggleQueueMode()

        viewModel.handleQueueSelection(for: items[1], modifiers: [])
        viewModel.handleQueueSelection(for: items[3], modifiers: [.shift])
        let expectedPreview = Set([items[1], items[0], items[2], items[3]].map(\.id))
        XCTAssertEqual(viewModel.queueSelectionPreview, expectedPreview)
        XCTAssertEqual(viewModel.pasteQueue, [items[1].id])

        viewModel.handleModifierFlagsChanged([])

        XCTAssertTrue(viewModel.queueSelectionPreview.isEmpty)
        XCTAssertEqual(viewModel.pasteQueue, [items[0].id, items[2].id, items[3].id])
    }

    func testShiftSelectionTogglesExistingRange() {
        let items = Array(mockService.history.prefix(3))
        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.first)

        viewModel.handleQueueSelection(for: items[0], modifiers: [.shift])
        viewModel.handleQueueSelection(for: items[2], modifiers: [.shift])
        XCTAssertEqual(viewModel.queueSelectionPreview, Set(items.map(\.id)))

        viewModel.handleModifierFlagsChanged([])

        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
        XCTAssertEqual(viewModel.pasteMode, .clipboard)
        XCTAssertTrue(viewModel.queueSelectionPreview.isEmpty)
    }

    func testShiftSelectionAddsAndRemovesMixedItems() {
        let items = Array(mockService.history.prefix(4))

        viewModel.toggleQueueMode()

        viewModel.handleQueueSelection(for: items[0], modifiers: [])
        viewModel.handleQueueSelection(for: items[3], modifiers: [.shift])

        XCTAssertEqual(viewModel.queueSelectionPreview, Set(items[0...3].map(\.id)))

        viewModel.handleModifierFlagsChanged([])

        XCTAssertEqual(viewModel.pasteQueue, [items[1].id, items[2].id, items[3].id])
        XCTAssertTrue(viewModel.queueSelectionPreview.isEmpty)
    }

    func testShiftSelectionAddsRangeAboveAnchorAnchorsFirst() {
        let items = Array(mockService.history.prefix(4))
        let baseline = [items[0], items[1], items[2], items[3]]

        let selection = viewModel.makeShiftSelectionRange(
            baselineItems: baseline,
            anchorIndex: 3,
            currentIndex: 1
        )

        XCTAssertEqual(selection.map(\.id), [items[3].id, items[2].id, items[1].id])
    }

    func testShiftSelectionResetsAnchorAfterModifierChange() {
        let items = Array(mockService.history.prefix(3))

        viewModel.toggleQueueMode()

        viewModel.handleQueueSelection(for: items[0], modifiers: [])

        viewModel.handleModifierFlagsChanged([.shift])
        viewModel.handleQueueSelection(for: items[2], modifiers: [.shift])

        XCTAssertEqual(viewModel.queueSelectionPreview, Set([items[2].id]))

        viewModel.handleModifierFlagsChanged([])
        XCTAssertEqual(viewModel.pasteQueue, [items[0].id])
        XCTAssertTrue(viewModel.queueSelectionPreview.isEmpty)
    }

    func testShiftSelectionFirstShiftClickShowsPreview() {
        let items = Array(mockService.history.prefix(3))

        viewModel.toggleQueueMode()

        viewModel.handleQueueSelection(for: items[1], modifiers: [.shift])

        XCTAssertEqual(viewModel.queueSelectionPreview, Set([items[1].id]))
        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
    }

    func testShiftSelectionStartingWithShiftProducesRange() {
        let items = Array(mockService.history.prefix(4))

        viewModel.toggleQueueMode()

        viewModel.handleQueueSelection(for: items[3], modifiers: [.shift])
        XCTAssertEqual(viewModel.queueSelectionPreview, Set([items[3].id]))
        XCTAssertTrue(viewModel.pasteQueue.isEmpty)

        viewModel.handleQueueSelection(for: items[1], modifiers: [.shift])
        let expectedPreview = Set([items[3], items[2], items[1]].map(\.id))
        XCTAssertEqual(viewModel.queueSelectionPreview, expectedPreview)

        viewModel.handleModifierFlagsChanged([])

        XCTAssertEqual(viewModel.pasteQueue, [items[3].id, items[2].id, items[1].id])
        XCTAssertTrue(viewModel.queueSelectionPreview.isEmpty)
    }

    func testQueueBadgeReflectsShiftSelectionPreview() {
        let items = Array(mockService.history.prefix(3))

        viewModel.toggleQueueMode()

        viewModel.handleQueueSelection(for: items[0], modifiers: [])
        XCTAssertEqual(viewModel.queueBadge(for: items[0]), 1)

        viewModel.handleQueueSelection(for: items[2], modifiers: [.shift])

        XCTAssertNil(viewModel.queueBadge(for: items[0]))
        XCTAssertEqual(viewModel.queueBadge(for: items[1]), 1)
        XCTAssertEqual(viewModel.queueBadge(for: items[2]), 2)

        viewModel.handleModifierFlagsChanged([])

        XCTAssertNil(viewModel.queueBadge(for: items[0]))
        XCTAssertEqual(viewModel.queueBadge(for: items[1]), 1)
        XCTAssertEqual(viewModel.queueBadge(for: items[2]), 2)
        XCTAssertEqual(viewModel.pasteQueue, [items[1].id, items[2].id])
    }

    func testShiftSelectionUpwardOverExistingRangeRemovesIt() {
        let items = Array(mockService.history.prefix(4))

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items[3])

        viewModel.handleQueueSelection(for: items[1], modifiers: [.shift])

        let expectedPreview = Set([items[3], items[2], items[1]].map(\.id))
        XCTAssertEqual(viewModel.queueSelectionPreview, expectedPreview)

        viewModel.handleModifierFlagsChanged([])

        XCTAssertEqual(viewModel.pasteQueue, [items[0].id])
        XCTAssertTrue(viewModel.queueSelectionPreview.isEmpty)
    }

    func testQueueBadgeKeepsExistingOrderDuringPreview() {
        let items = Array(mockService.history.prefix(3))

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.last)

        XCTAssertEqual(viewModel.queueBadge(for: items[0]), 1)
        XCTAssertEqual(viewModel.queueBadge(for: items[1]), 2)
        XCTAssertEqual(viewModel.queueBadge(for: items[2]), 3)

        viewModel.handleQueueSelection(for: items[0], modifiers: [.shift])

        XCTAssertNil(viewModel.queueBadge(for: items[0]))
        XCTAssertNil(viewModel.queueBadge(for: items[1]))
        XCTAssertNil(viewModel.queueBadge(for: items[2]))
    }

    func testShiftSelectionUpwardFromAnchorReordersQueue() {
        let items = Array(mockService.history.prefix(4))

        viewModel.toggleQueueMode()

        viewModel.handleQueueSelection(for: items[0], modifiers: [])
        viewModel.handleQueueSelection(for: items[1], modifiers: [])
        XCTAssertEqual(viewModel.pasteQueue, [items[0].id, items[1].id])

        viewModel.handleQueueSelection(for: items[0], modifiers: [.shift])

        let expectedPreview = Set([items[1], items[0]].map(\.id))
        XCTAssertEqual(viewModel.queueSelectionPreview, expectedPreview)
        XCTAssertEqual(viewModel.pasteQueue, [items[0].id, items[1].id])

        viewModel.handleModifierFlagsChanged([])

        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
        XCTAssertEqual(viewModel.pasteMode, .clipboard)
        XCTAssertTrue(viewModel.queueSelectionPreview.isEmpty)
    }

    func testShiftSelectionWithQueuedAnchorUsesDisplayOrderRange() {
        let items = Array(mockService.history.prefix(5))

        viewModel.toggleQueueMode()

        viewModel.handleQueueSelection(for: items[3], modifiers: [])
        XCTAssertEqual(viewModel.pasteQueue, [items[3].id])

        viewModel.handleQueueSelection(for: items[4], modifiers: [.shift])

        let expectedPreview = Set([items[3], items[0], items[1], items[2], items[4]].map(\.id))
        XCTAssertEqual(viewModel.queueSelectionPreview, expectedPreview)

        viewModel.handleModifierFlagsChanged([])

        XCTAssertEqual(viewModel.pasteQueue, [items[0].id, items[1].id, items[2].id, items[4].id])
        XCTAssertTrue(viewModel.queueSelectionPreview.isEmpty)
    }
    func testQueueSelectionStartsMonitoringAndCopiesFirstItem() {
        let items = Array(mockService.history.prefix(2))

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.last)

        XCTAssertTrue(pasteMonitor.isMonitoring)
        XCTAssertEqual(mockService.lastRecopiedItem?.id, items[0].id)
    }

    func testQueueSelectionIgnoredWhenPermissionMissing() {
        pasteMonitor.hasPermission = false
        let items = Array(mockService.history.prefix(2))

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.last)

        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
        XCTAssertEqual(viewModel.pasteMode, .clipboard)
        XCTAssertFalse(pasteMonitor.isMonitoring)
    }

    func testQueueSelectionIgnoredWhenQueueModeDisabled() {
        let target = mockService.history[0]

        viewModel.handleQueueSelection(for: target, modifiers: [])

        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
        XCTAssertEqual(viewModel.pasteMode, .clipboard)
    }

    func testExternalCopyWhileQueueModeActiveResetsQueue() {
        let items = Array(mockService.history.prefix(2))

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.last)

        mockService.copyToClipboard("External Copy", fromEditor: false)

        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
        XCTAssertEqual(viewModel.pasteMode, .clipboard)
    }

    func testQueueModeLocksLiveEditorAndPreventsClipboardWrites() {
        let item = mockService.history[0]
        viewModel.currentClipboardContent = "Clipboard"
        viewModel.editorText = "Draft"
        viewModel.beginClipboardEditing()
        viewModel.editorText = "Changed"
        mockService.writeToClipboardOnlyCalled = false

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: [item], anchor: item)

        XCTAssertEqual(viewModel.clipboardEditorMode, .display)
        XCTAssertEqual(viewModel.editorText, item.content)
        XCTAssertFalse(mockService.writeToClipboardOnlyCalled)

        viewModel.beginClipboardEditing()
        XCTAssertEqual(viewModel.clipboardEditorMode, .display)

        viewModel.editorText = "Manual edit"
        viewModel.commitClipboardEditor()
        XCTAssertFalse(mockService.writeToClipboardOnlyCalled)
        XCTAssertEqual(viewModel.editorText, item.content)

        viewModel.clearEditor()
        viewModel.copyEditor()
        XCTAssertFalse(mockService.writeToClipboardOnlyCalled)
        XCTAssertEqual(mockService.currentClipboardContent, item.content)
    }

    func testQueueModePreventsLiveEditorSaveTrimAndFormat() async {
        let item = mockService.history[0]

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: [item], anchor: item)

        viewModel.editorText = "  Changed  "
        XCTAssertFalse(viewModel.trimEditor())
        guard case .failed = viewModel.formatEditor(as: .json) else {
            return XCTFail("Expected format failure while queue mode is active")
        }

        let savedCount = await viewModel.saveEditorToHistory()

        XCTAssertEqual(savedCount, 0)
        XCTAssertEqual(mockService.addEditorItemsCallCount, 0)
        XCTAssertEqual(viewModel.editorText, "  Changed  ")
    }

    func testPasteCommandAdvancesQueueInQueueMode() async {
        let items = Array(mockService.history.prefix(2))
        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.last)

        pasteMonitor.simulatePasteCommand()

        await Task.yield()

        XCTAssertEqual(viewModel.pasteQueue, [items[1].id])
        XCTAssertEqual(mockService.lastRecopiedItem?.id, items[0].id)
    }

    func testPasteCommandCyclesQueueInToggleMode() async {
        let items = Array(mockService.history.prefix(2))
        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.last)
        viewModel.toggleQueueRepetition()

        pasteMonitor.simulatePasteCommand()

        await Task.yield()

        XCTAssertEqual(viewModel.pasteQueue, [items[1].id, items[0].id])
        XCTAssertEqual(mockService.lastRecopiedItem?.id, items[0].id)
    }

    func testResetPasteQueueClearsStateAndStopsMonitoring() {
        let items = Array(mockService.history.prefix(2))
        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.last)

        viewModel.resetPasteQueue()

        XCTAssertEqual(viewModel.pasteMode, .clipboard)
        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
        XCTAssertFalse(pasteMonitor.isMonitoring)
    }

    func testPasteCommandUntilQueueEmptiesStopsMonitoring() async {
        let items = Array(mockService.history.prefix(2))
        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.last)

        pasteMonitor.simulatePasteCommand()
        await Task.yield()
        pasteMonitor.simulatePasteCommand()
        await Task.yield()

        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
        XCTAssertFalse(pasteMonitor.isMonitoring)
        XCTAssertEqual(viewModel.pasteMode, .clipboard)
    }

    func testUpdateFilteredItemsRespectsQueueOrdering() {
        let items = mockService.history
        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: [items[2], items[0]], anchor: items[0])
        viewModel.loadHistory()

        XCTAssertEqual(viewModel.history.prefix(2).map(\.id), [items[2].id, items[0].id])
    }

    func testQueueOnceCompletionKeepsLastClipboardForDelayedReaders() async {
        let items = Array(mockService.history.prefix(2))

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.last)

        pasteMonitor.simulatePasteCommand()
        await Task.yield()
        pasteMonitor.simulatePasteCommand()
        await Task.yield()
        await Task.yield()

        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
        XCTAssertEqual(viewModel.pasteMode, .clipboard)
        XCTAssertEqual(mockService.currentClipboardContent, items[1].content)
    }

    func testQueueOnceCompletionKeepsLiveEditorInSyncWithClipboard() async {
        let items = Array(mockService.history.prefix(1))

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: items, anchor: items.first)

        XCTAssertEqual(viewModel.editorText, items[0].content)

        pasteMonitor.simulatePasteCommand()
        await Task.yield()

        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
        XCTAssertEqual(viewModel.pasteMode, .clipboard)
        XCTAssertEqual(viewModel.editorText, items[0].content)
        XCTAssertEqual(viewModel.currentClipboardContent, items[0].content)
    }

    func testManualCopyClearsQueueAndReturnsToClipboardMode() {
        let items = Array(mockService.history.prefix(2))

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: [items[0]], anchor: items[0])

        viewModel.selectHistoryItem(items[1])

        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
        XCTAssertEqual(viewModel.pasteMode, .clipboard)
    }
    func testShiftSelectionMixedQueueAndNewItemsRemovesQueuedOnes() {
        let items = Array(mockService.history.prefix(4))

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: Array(items[0...1]), anchor: items[1])

        viewModel.handleQueueSelection(for: items[3], modifiers: [.shift])

        XCTAssertEqual(viewModel.queueBadge(for: items[0]), 1)
        XCTAssertNil(viewModel.queueBadge(for: items[1]))
        XCTAssertEqual(viewModel.queueBadge(for: items[2]), 2)
        XCTAssertEqual(viewModel.queueBadge(for: items[3]), 3)

        viewModel.handleModifierFlagsChanged([])

        XCTAssertEqual(viewModel.pasteQueue, [items[0].id, items[2].id, items[3].id])
    }

    func testQueuePersistsWhenHistoryRecopyMatchesExpectedHead() {
        let items = Array(mockService.history.prefix(3))

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: [items[0], items[1]], anchor: items[1])

        let initialQueue = viewModel.pasteQueue
        XCTAssertEqual(initialQueue.count, 2)

        mockService.onHistoryChanged?(items[0])

        XCTAssertEqual(viewModel.pasteQueue, initialQueue)
        XCTAssertEqual(viewModel.pasteMode, .queueOnce)
    }

    func testQueueResetsWhenHistoryRecopyIsUnexpected() {
        let items = Array(mockService.history.prefix(3))

        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: [items[0], items[1]], anchor: items[1])

        let unexpected = ClipItem(content: "Unexpected")
        mockService.onHistoryChanged?(unexpected)

        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
        XCTAssertEqual(viewModel.pasteMode, .clipboard)
    }
}

extension PasteQueueModeTests {
    func testDesktopNoteFilterKeepsQueuedItemsVisibleInPasteOrder() {
        let note = mockService.history[0]
        let queuedNote = mockService.history[1]
        let queuedText = mockService.history[2]
        postedNoteIDs.send([note.id, queuedNote.id])
        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: [queuedText, queuedNote], anchor: queuedNote)

        viewModel.showOnlyDesktopNotes = true
        XCTAssertEqual(viewModel.history.map(\.id), [queuedText.id, queuedNote.id, note.id])
        XCTAssertEqual(viewModel.nextQueuedItem()?.id, queuedText.id)

        postedNoteIDs.send([note.id])
        XCTAssertEqual(viewModel.history.map(\.id), [queuedText.id, queuedNote.id, note.id])

        viewModel.didSendQueuedPaste(queuedText)
        XCTAssertEqual(viewModel.history.map(\.id), [queuedNote.id, note.id])
        XCTAssertEqual(viewModel.nextQueuedItem()?.id, queuedNote.id)
        viewModel.handleQueueSelection(for: queuedNote, modifiers: [])
        XCTAssertEqual(viewModel.history.map(\.id), [note.id])
    }

    func testDroppingInNormalModeMakesDraggedItemFirstWithoutCopying() throws {
        let item = mockService.history[3]
        let copies = mockService.recopyFromHistoryCallCount
        let session = try XCTUnwrap(viewModel.beginQueueReorder(itemID: item.id))
        XCTAssertEqual(viewModel.pasteMode, .clipboard)
        XCTAssertTrue(viewModel.commitQueueReorder(session, target: .end))

        XCTAssertEqual(viewModel.pasteMode, .queueOnce)
        XCTAssertEqual(viewModel.pasteQueue, [item.id])
        XCTAssertEqual(viewModel.queueBadge(for: item), 1)
        XCTAssertEqual(viewModel.history.first?.id, item.id)
        XCTAssertEqual(mockService.recopyFromHistoryCallCount, copies)
        XCTAssertTrue(pasteMonitor.isMonitoring)
    }

    func testSelectionAfterDragStartsQueueAppendsToDraggedItem() throws {
        let first = mockService.history[3]
        let second = mockService.history[1]

        let session = try XCTUnwrap(viewModel.beginQueueReorder(itemID: first.id))
        XCTAssertTrue(viewModel.commitQueueReorder(session, target: .end))
        viewModel.handleQueueSelection(for: second, modifiers: [])

        XCTAssertEqual(viewModel.pasteQueue, [first.id, second.id])
        XCTAssertEqual(viewModel.queueBadge(for: first), 1)
        XCTAssertEqual(viewModel.queueBadge(for: second), 2)
    }

    func testDraggingInActiveLoopingQueueAppendsWithoutReplacingExistingItems() throws {
        let items = Array(mockService.history.prefix(3))
        viewModel.toggleQueueMode()
        viewModel.queueSelection(items: Array(items.prefix(2)), anchor: items[1])
        viewModel.toggleQueueRepetition()

        let session = try XCTUnwrap(viewModel.beginQueueReorder(itemID: items[2].id))
        XCTAssertEqual(viewModel.pasteQueue, [items[0].id, items[1].id])
        XCTAssertTrue(viewModel.commitQueueReorder(session, target: .end))

        XCTAssertEqual(viewModel.pasteMode, .queueToggle)
        XCTAssertEqual(viewModel.pasteQueue, items.map(\.id))
    }

    func testNormalModeDragRejectedWhenPermissionMissing() {
        pasteMonitor.hasPermission = false

        XCTAssertNil(viewModel.beginQueueReorder(itemID: mockService.history[3].id))

        XCTAssertEqual(viewModel.pasteMode, .clipboard)
        XCTAssertTrue(viewModel.pasteQueue.isEmpty)
        XCTAssertNil(mockService.lastRecopiedItem)
        XCTAssertFalse(pasteMonitor.isMonitoring)
    }
}

private final class MockPasteCommandMonitor: PasteCommandMonitoring {
    private var handler: (() -> Void)?
    private(set) var isMonitoring = false
    var hasPermission: Bool = true

    func start(handler: @escaping () -> Void) -> Bool {
        guard hasPermission else { return false }
        self.handler = handler
        isMonitoring = true
        return true
    }

    func stop() {
        handler = nil
        isMonitoring = false
    }

    func simulatePasteCommand() {
        handler?()
    }
}
