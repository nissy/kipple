import AppKit
import XCTest
@testable import Kipple

@MainActor
final class MCPIntegrationTests: XCTestCase {
    private struct Fixture {
        let integration: MCPIntegration
        let service: ModernClipboardService
    }

    private func fixture(
        service suppliedService: ModernClipboardService? = nil,
        showDesktopNote: @escaping @MainActor @Sendable (ClipItem) -> Bool = { _ in false }
    ) throws -> Fixture {
        let suite = "Kipple.MCPIntegrationTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: "mcpEnabled")
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        let service = try suppliedService ?? ModernClipboardService(testRepository: SwiftDataRepository.make(inMemory: true))
        let integration = MCPIntegration(service: service, defaults: defaults, listener: nil, showDesktopNote: showDesktopNote)
        return Fixture(integration: integration, service: service)
    }

    func testDesktopNoteOptionDisplaysOnlySelectedItemsAndReusesTheOpenNote() async throws {
        let service = ModernClipboardService(testRepository: try SwiftDataRepository.make(inMemory: true))
        let adapter = ModernClipboardServiceAdapter(modernService: service, refreshPeriodically: false)
        let coordinator = DesktopNoteWindowCoordinator(adapter: adapter)
        let context = try fixture(service: service) { coordinator.showProtectedNote($0) }
        let title = UUID().uuidString
        let item = MCPRegistration.Item(content: "Follow up tomorrow", title: title, desktopNote: true)
        let request = MCPEnvelope(version: 1, request: .init(requestId: UUID(), items: [
            .init(content: "Copy this first"), item, .init(content: "Keep in history", desktopNote: false), item
        ]))
        let data = try JSONEncoder().encode(request)
        let result = try JSONDecoder().decode(MCPReceipt.self, from: await context.integration.respond(data))
        XCTAssertEqual(result.status, "completed")
        XCTAssertEqual(result.items.map(\.desktopNote), [nil, .posted, nil, .posted])
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "Copy this first")
        guard result.items.count == 4 else { return }
        let noteID = result.items[1].id
        XCTAssertEqual(result.items[3].id, noteID)
        XCTAssertTrue(coordinator.isPosted(noteID))
        XCTAssertFalse(coordinator.isPosted(result.items[0].id))
        XCTAssertFalse(coordinator.isPosted(result.items[2].id))
        let note = try XCTUnwrap(NSApp.windows.first { $0.title == title && $0.isVisible } as? DesktopNotePanel)
        defer { if note.isVisible { note.close() } }

        let duplicate = await context.integration.register(.init(version: 1, request: .init(requestId: UUID(), items: [item])))
        XCTAssertEqual(duplicate.items.first?.id, noteID)
        XCTAssertEqual(duplicate.items.first?.desktopNote, .posted)
        XCTAssertEqual(NSApp.windows.filter { $0.title == title && $0.isVisible }, [note])
        XCTAssertEqual(note.level, .floating)
        let history = await service.getHistory()
        XCTAssertEqual(history.count, 3)

        await coordinator.toggle(noteID, on: nil)
        await service.writeToClipboardOnly("Later copy")
        let replay = try JSONDecoder().decode(MCPReceipt.self, from: await context.integration.respond(data))
        XCTAssertTrue(replay.replayed)
        XCTAssertEqual(replay.items.map(\.desktopNote), result.items.map(\.desktopNote))
        XCTAssertFalse(coordinator.isPosted(noteID))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "Later copy")
    }

    func testDesktopNoteDisplayFailureKeepsTheRegisteredItemAndClipboardResult() async throws {
        let context = try fixture()
        let request = MCPEnvelope(version: 1, request: .init(requestId: UUID(), items: [
            .init(content: "Keep the registered item", desktopNote: true)
        ]))
        let result = await context.integration.register(request)
        XCTAssertEqual(result.status, "desktop_note_failed")
        XCTAssertEqual(result.clipboardWrite, "written")
        XCTAssertEqual(result.items.first?.desktopNote, .failed)
        let history = await context.service.getHistory()
        let item = try XCTUnwrap(history.first)
        XCTAssertEqual(item.id, result.items.first?.id)
        let replay = await context.integration.register(request)
        XCTAssertTrue(replay.replayed)
        XCTAssertEqual(replay.items.first?.desktopNote, .failed)
        await context.service.deleteItem(item)
        let remaining = await context.service.getHistory()
        XCTAssertTrue(remaining.isEmpty)
    }

    func testTokenlessRegistrationReplaysAfterReenableWithoutCopy() async throws {
        let context = try fixture()
        let integration = context.integration
        let request = MCPRegistration(requestId: UUID(), items: [.init(content: "AI result", title: "Result")])
        let first = await integration.register(.init(version: 1, request: request))
        XCTAssertEqual(first.status, "completed")
        await context.service.writeToClipboardOnly("Later user copy")
        integration.enabled = false
        let rejected = await integration.register(.init(version: 1, request: request))
        XCTAssertEqual(rejected.code, "INTEGRATION_DISABLED")
        integration.enabled = true
        let replay = await integration.register(.init(version: 1, request: request))
        XCTAssertTrue(replay.replayed)
        XCTAssertEqual(replay.items.map(\.id), first.items.map(\.id))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "Later user copy")
        var changed = request
        changed.items[0].content = "Changed request"
        let conflict = await integration.register(.init(version: 1, request: changed))
        XCTAssertEqual(conflict.code, "REQUEST_ID_CONFLICT")
    }

    func testConfigurationContainsOnlyCommandAndDoesNotEnterHistory() async throws {
        let context = try fixture()
        let copied = await context.integration.copyConfiguration()
        XCTAssertTrue(copied)
        let configuration = try XCTUnwrap(NSPasteboard.general.string(forType: .string))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(configuration.utf8)) as? [String: Any])
        let servers = try XCTUnwrap(root["mcpServers"] as? [String: [String: String]])
        let server = try XCTUnwrap(servers["kipple"])
        XCTAssertEqual(Set(server.keys), ["command"])
        XCTAssertTrue(try XCTUnwrap(server["command"]).hasSuffix("/Contents/Helpers/KippleMCP"))
        let visible = await context.service.getCurrentClipboardContent()
        XCTAssertEqual(visible, configuration)
        let history = await context.service.getHistory()
        XCTAssertTrue(history.isEmpty)
        context.integration.enabled = false
        context.integration.enabled = true
        let copiedAgain = await context.integration.copyConfiguration()
        XCTAssertTrue(copiedAgain)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), configuration)
    }

    func testDisabledMCPDoesNotRegisterOrCopySettings() async throws {
        let context = try fixture()
        await context.service.writeToClipboardOnly("Keep this clipboard")
        context.integration.enabled = false
        for format in MCPIntegration.ConfigurationFormat.allCases {
            let copied = await context.integration.copyConfiguration(for: format)
            XCTAssertFalse(copied)
        }
        let result = await context.integration.register(.init(
            version: 1, request: .init(requestId: UUID(), items: [.init(content: "Blocked")])
        ))
        XCTAssertEqual(result.code, "INTEGRATION_DISABLED")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "Keep this clipboard")
        let history = await context.service.getHistory()
        XCTAssertTrue(history.isEmpty)
    }

    func testAllConfigurationFormatsCopyWithoutEnteringHistory() async throws {
        let context = try fixture()
        for format in MCPIntegration.ConfigurationFormat.allCases {
            let copied = await context.integration.copyConfiguration(for: format)
            XCTAssertTrue(copied)
            let expected = try MCPIntegration.configuration(for: format)
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), expected)
            let visible = await context.service.getCurrentClipboardContent()
            XCTAssertEqual(visible, expected)
            let history = await context.service.getHistory()
            XCTAssertTrue(history.isEmpty)
        }
    }

    func testDisablingMCPImmediatelyBeforeConfigurationWritePreservesClipboard() async throws {
        for format in MCPIntegration.ConfigurationFormat.allCases {
            for reenable in [false, true] {
                let context = try fixture()
                let integration = context.integration
                await context.service.writeToClipboardOnly("Keep this clipboard")
                let observer = NotificationCenter.default.addObserver(forName: .mcpWillCopy, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated {
                        integration.enabled = false
                        if reenable { integration.enabled = true }
                    }
                }
                let copied = await integration.copyConfiguration(for: format)
                NotificationCenter.default.removeObserver(observer)
                XCTAssertFalse(copied)
                XCTAssertEqual(NSPasteboard.general.string(forType: .string), "Keep this clipboard")
            }
        }
    }

    func testDisablingMCPImmediatelyBeforeRegistrationWritePreservesClipboard() async throws {
        for reenable in [false, true] {
            let context = try fixture { _ in
                XCTFail("A disabled MCP request must not show a desktop note")
                return true
            }
            let integration = context.integration
            await context.service.writeToClipboardOnly("Keep this clipboard")
            let observer = NotificationCenter.default.addObserver(forName: .mcpWillCopy, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    integration.enabled = false
                    if reenable { integration.enabled = true }
                }
            }
            let result = await integration.register(.init(
                version: 1, request: .init(requestId: UUID(), items: [.init(content: "AI result", desktopNote: true)])
            ))
            NotificationCenter.default.removeObserver(observer)
            XCTAssertEqual(result.status, "clipboard_failed")
            XCTAssertEqual(result.items.first?.desktopNote, .failed)
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), "Keep this clipboard")
        }
    }

    func testEightyThousandCharactersAreCopiedExactlyAndLargerBatchIsRejected() async throws {
        for character in ["a", "あ", "😀"] {
            let context = try fixture()
            let content = String(repeating: character, count: 80_000)
            let result = await context.integration.register(.init(
                version: 1, request: .init(requestId: UUID(), items: [.init(content: content)])
            ))
            XCTAssertEqual(result.status, "completed")
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), content)
            let rejected = await context.integration.register(.init(
                version: 1, request: .init(requestId: UUID(), items: [
                    .init(content: "Must not be registered"), .init(content: content + character)
                ])
            ))
            XCTAssertEqual(rejected.code, "PAYLOAD_TOO_LARGE")
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), content)
            let history = await context.service.getHistory()
            XCTAssertEqual(history.map(\.content), [content])
        }
    }

    func testIPCRejectsRemovedFieldsAndAcceptsTokenlessEnvelope() async throws {
        let context = try fixture()
        let envelope = MCPEnvelope(version: 1, request: .init(requestId: UUID(), items: [.init(content: "Test")]))
        let data = try JSONEncoder().encode(envelope)
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for field in ["token", "connectionId", "folderBookmark", "unexpected"] {
            var object = original
            object[field] = "obsolete"
            let response = await context.integration.respond(try JSONSerialization.data(withJSONObject: object))
            XCTAssertEqual(try JSONDecoder().decode(MCPReceipt.self, from: response).code, "INVALID_INPUT")
        }
        for field in ["sensitive", "expiresAt"] {
            var object = original
            object["request"] = [
                "requestId": UUID().uuidString,
                "items": [["content": "Must not be registered", field: "removed"]]
            ]
            let response = await context.integration.respond(try JSONSerialization.data(withJSONObject: object))
            XCTAssertEqual(try JSONDecoder().decode(MCPReceipt.self, from: response).code, "INVALID_INPUT")
            let history = await context.service.getHistory()
            XCTAssertTrue(history.isEmpty)
        }
        let response = await context.integration.respond(data)
        XCTAssertEqual(try JSONDecoder().decode(MCPReceipt.self, from: response).status, "completed")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "Test")
    }
}
