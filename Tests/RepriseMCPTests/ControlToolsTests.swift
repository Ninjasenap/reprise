import Darwin
import Foundation
@testable import RepriseCore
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

    /// Runs the helper's own loop over files, as `main` does over stdio.
    private func serve(_ session: inout OfflineSession, _ input: String) throws -> (status: Int32, lines: [String]) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("input"), sink = folder.appendingPathComponent("output")
        try Data(input.utf8).write(to: source)
        try Data().write(to: sink)
        let reader = try FileHandle(forReadingFrom: source), writer = try FileHandle(forWritingTo: sink)
        defer {
            try? reader.close()
            try? writer.close()
        }
        let status = OfflineServer.run(&session, input: reader, output: writer)
        let output = String(decoding: try Data(contentsOf: sink), as: UTF8.self)
        return (status, output.split(separator: "\n").map(String.init))
    }

    private static let listRequest = #"{"jsonrpc":"2.0","id":7,"method":"tools/list"}"#

    /// The client keeps one helper for the whole day. If it ended at a bad line, every tool would be gone until the
    /// client was restarted.
    @Test func aBadLineIsAnsweredAndTheSessionGoesOn() throws {
        var session = try ready(Peer())
        let long = String(repeating: "a", count: MessageLines.limit * 3)
        let result = try serve(&session, "\n \t\r\n\(long)\n{\"a\":\u{1}}\n\(Self.listRequest)\n")
        #expect(result.status == 0)
        // Neither line was read as a message, so there is no id to give back. The revision that the helper offers
        // first leaves the member out in that case, and its schema does not allow null.
        #expect(result.lines.dropLast() == [
            #"{"error":{"code":-32600,"message":"Request too large"},"jsonrpc":"2.0"}"#,
            #"{"error":{"code":-32700,"message":"Parse error"},"jsonrpc":"2.0"}"#,
        ])
        #expect(result.lines.last?.contains(#""id":7"#) == true && result.lines.last?.contains("reprise_status") == true)
    }

    /// The other modes end at the first line that is not a message, as before.
    @Test func theOtherModesStillEndAtABadLine() throws {
        for input in ["\n", String(repeating: "a", count: MessageLines.limit + 1) + "\n"] {
            var session = OfflineSession()
            let result = try serve(&session, input + #"{"jsonrpc":"2.0","id":1,"method":"ping"}"# + "\n")
            #expect(result.status == 65 && result.lines.isEmpty)
        }
    }

    @Test func theInitializedNotificationMayCarryMore() throws {
        var session = OfflineSession(control: Peer().tools())
        _ = try send(&session, ["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": [
            "protocolVersion": "2025-11-25", "capabilities": [String: Any](),
            "clientInfo": ["name": "synthetic", "version": "1"],
        ] as [String: Any]])
        let extra = try send(&session, ["jsonrpc": "2.0", "method": "notifications/initialized", "later": true,
                                        "params": ["state": "synthetic"]] as [String: Any])
        #expect(extra == nil)
        let reply = try send(&session, ["jsonrpc": "2.0", "id": 1, "method": "tools/list"])
        #expect((reply?["result"] as? [String: Any])?["tools"] != nil)
    }

    /// Revision 2025-03-26 obliges a server to accept batches. This one answers an array with an error, so it
    /// agrees on the revision before that one instead.
    @Test func agreesOnlyToRevisionsItCanHonour() throws {
        func answer(_ asked: String) throws -> String? {
            var session = OfflineSession(control: Peer().tools())
            let reply = try send(&session, ["jsonrpc": "2.0", "id": 0, "method": "initialize", "params": [
                "protocolVersion": asked, "capabilities": [String: Any](),
            ] as [String: Any]])
            return (reply?["result"] as? [String: Any])?["protocolVersion"] as? String
        }
        for known in ["2025-11-25", "2025-06-18", "2024-11-05"] { #expect(try answer(known) == known) }
        #expect(try answer("2025-03-26") == "2024-11-05")
        // Unknown revisions get the latest one, and the client decides whether to go on.
        for unknown in ["2099-01-01", "2024-10-07", "", "synthetic"] { #expect(try answer(unknown) == "2025-11-25") }

        var session = try ready(Peer(), version: "2024-11-05")
        let batch = try session.reply(Data(#"[{"jsonrpc":"2.0","id":1,"method":"ping"}]"#.utf8))
        #expect(batch == Data(#"{"error":{"code":-32700,"message":"Parse error"},"jsonrpc":"2.0"}"#.utf8))
    }

    @Test func modesAreSeparate() {
        #expect(OfflineServer.mode(["--control"]) == .control)
        #expect(OfflineServer.mode(["--control", "--context"]) == nil)
    }

    @Test func passesACallToTheAppWithTheClientsName() throws {
        let peer = Peer()
        for version in ["2025-11-25", "2025-06-18", "2024-11-05"] { _ = try ready(peer, version: version) }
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

    /// An answer that cannot be read came after the request was sent, so the same holds for it.
    @Test func anUnreadableAnswerIsNotCalledUnsent() throws {
        for answer in ["", "synthetic", #"{"ok":"yes"}"#] {
            let tools = ControlTools { _ in Data(answer.utf8) }
            let result = try #require(tools.call(name: "reprise_undo", arguments: ["requested_by": "user"], client: "x"))
            let text = try #require((result["content"] as? [[String: String]])?.first?["text"])
            #expect(result["isError"] as? Bool == true)
            #expect(!text.contains("Inget har ändrats") && text.contains("reprise_status"))
        }
    }

    /// Over a socket of the test's own. With every slot taken, the app's words reach the assistant as they are,
    /// where the helper used to guess that Reprise was closed or late.
    @Test func saysWhenRepriseHasTooManyRequests() throws {
        let folder = URL(fileURLWithPath: "/private/tmp/rm-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = try ControlServer(directory: folder, requestSeconds: 600) { $0 }
        defer { server.stop() }

        // Silent connections hold their slots until the time limit, which is set long after this test.
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(ControlSocket.path(in: folder).utf8)) }
        let silent = (0..<ControlServer.maximumPending).map { _ in
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            #expect(connected == 0)
            return fd
        }
        defer { silent.forEach { close($0) } }

        let tools = ControlTools { try ControlSocket.send($0, directory: folder) }
        let result = try #require(tools.call(name: "reprise_status", arguments: [:], client: "synthetic"))
        #expect((result["content"] as? [[String: String]])?.first?["text"] == ControlSocket.busyText)
        #expect(ControlSocket.busyText == "Reprise har för många samtidiga förfrågningar. Inget har ändrats.")
        #expect(result["isError"] as? Bool == true)
    }
}
