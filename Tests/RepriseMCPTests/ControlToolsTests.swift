import Foundation
import RepriseCore
import Testing
@testable import RepriseMCP

struct ControlToolsTests {
    private final class Peer {
        var requests: [ControlRequest] = []
        var reply = ControlReply(ok: true, text: "SYNTHETIC")
        var failure: ControlSocketError?

        func tools() -> ControlTools {
            ControlTools { data in
                self.requests.append(try ControlRequest(data))
                if let failure = self.failure { throw failure }
                return try JSONEncoder().encode(self.reply)
            }
        }
    }

    private func send(_ session: inout OfflineSession, _ message: [String: Any]) throws -> [String: Any]? {
        let data = try JSONSerialization.data(withJSONObject: message)
        return try session.reply(data).flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    private func ready(_ peer: Peer, version: String = "2025-11-25") throws -> OfflineSession {
        var session = OfflineSession(control: peer.tools())
        let reply = try send(&session, ["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": [
            "protocolVersion": version, "capabilities": ["roots": ["listChanged": true]] as [String: Any],
            "clientInfo": ["name": "synthetic", "title": "Synthetic AI", "version": "1", "icons": [Any]()] as [String: Any],
        ] as [String: Any]])
        let result = try #require(reply?["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == version)
        #expect((result["instructions"] as? String)?.contains("reprise_status") == true)
        _ = try send(&session, ["jsonrpc": "2.0", "method": "notifications/initialized"])
        return session
    }

    @Test func modesAreSeparate() {
        #expect(OfflineServer.mode(["--control"]) == .control)
        #expect(OfflineServer.mode(["--control", "--context"]) == nil)
    }

    @Test func passesACallToTheAppWithTheClientsName() throws {
        let peer = Peer()
        for version in ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"] { _ = try ready(peer, version: version) }
        var session = try ready(peer)
        // Reused and numerous IDs are the client's business in a session that lasts all day.
        for _ in 0..<3 {
            let reply = try send(&session, ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": [
                "name": "reprise_switch_workspace", "_meta": ["progressToken": 1],
                "arguments": ["workspace": "Budget", "requested_by": "user"],
            ] as [String: Any]])
            let result = try #require(reply?["result"] as? [String: Any])
            #expect(result["isError"] as? Bool == false)
            #expect((result["content"] as? [[String: String]])?.first?["text"] == "SYNTHETIC")
        }
        #expect(peer.requests.count == 3 && !session.isExhausted)
        #expect(peer.requests.first == ControlRequest(client: "Synthetic AI", action: .switchWorkspace("Budget")))
    }

    @Test func everyToolIsListedAndMatchesTheParser() throws {
        var session = try ready(Peer())
        let reply = try send(&session, ["jsonrpc": "2.0", "id": 1, "method": "tools/list"])
        let tools = try #require((reply?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.compactMap { $0["name"] as? String } == ControlRequest.Tool.allCases.map(\.rawValue))
        for tool in tools {
            let kind = try #require((tool["name"] as? String).flatMap(ControlRequest.Tool.init))
            let schema = try #require(tool["inputSchema"] as? [String: Any])
            let names = Set(try #require(schema["properties"] as? [String: Any]).keys)
            let readOnly = (tool["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true
            #expect(names.subtracting(["requested_by", "reason"]) == ControlRequest.fields(kind))
            #expect((schema["required"] as? [String])?.contains("requested_by") == !readOnly)
        }
    }

    /// Clients decide from these hints whether to ask the user first, so each one has to be true of its tool.
    @Test func annotationsSayWhatEachToolCanDo() throws {
        struct Hints: Equatable { let readOnly, destructive, idempotent, openWorld: Bool? }
        func hints(_ readOnly: Bool, destructive: Bool, idempotent: Bool) -> Hints {
            Hints(readOnly: readOnly, destructive: destructive, idempotent: idempotent, openWorld: false)
        }
        let expected: [ControlRequest.Tool: Hints] = [
            .status: hints(true, destructive: false, idempotent: true),
            .windows: hints(true, destructive: false, idempotent: true),
            .findApps: hints(true, destructive: false, idempotent: true),
            // Hides windows and opens apps, and removes nothing. A second switch to the same workspace does nothing.
            .switchWorkspace: hints(false, destructive: false, idempotent: true),
            // Unlinks apps and replaces layouts.
            .arrange: hints(false, destructive: true, idempotent: false),
            // Removes workspaces and erases saved values.
            .configure: hints(false, destructive: true, idempotent: false),
            // Takes back a change, which can remove a workspace that was created.
            .undo: hints(false, destructive: true, idempotent: false),
        ]
        #expect(Set(expected.keys) == Set(ControlRequest.Tool.allCases))
        for tool in ControlTools.list {
            let kind = try #require((tool["name"] as? String).flatMap(ControlRequest.Tool.init))
            let stated = try #require(tool["annotations"] as? [String: Any])
            #expect(Hints(readOnly: stated["readOnlyHint"] as? Bool, destructive: stated["destructiveHint"] as? Bool,
                          idempotent: stated["idempotentHint"] as? Bool, openWorld: stated["openWorldHint"] as? Bool)
                        == expected[kind], "\(kind.rawValue)")
            // The app asks for requested_by on exactly the tools that are not read-only.
            #expect(stated["readOnlyHint"] as? Bool == kind.isReadOnly, "\(kind.rawValue)")
        }
    }

    @Test func explainsWhatWentWrong() throws {
        let peer = Peer(), tools = peer.tools()
        func call() throws -> (String, Bool) {
            let result = try #require(tools.call(name: "reprise_status", arguments: [:], client: "x"))
            return ((result["content"] as? [[String: String]])?.first?["text"] ?? "", result["isError"] as? Bool ?? false)
        }
        peer.reply = .init(ok: false, text: "Nej")
        #expect(try call() == ("Nej", true))
        peer.failure = .unreachable
        #expect(try call().0.contains("Inget har ändrats") && call().1)
        // The change may have happened, so nothing may claim otherwise.
        peer.failure = .noReply
        #expect(try !call().0.contains("Inget har ändrats") && call().1)
        #expect(tools.call(name: "reprise_close", arguments: [:], client: "x") == nil)
    }
}
