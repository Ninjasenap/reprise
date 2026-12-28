import Foundation
import Testing
@testable import RepriseMCP

private let marker = "SYNTHETIC-MARKER-51C2"
private let firstCode = "0123456789abcdef"
private let secondCode = "fedcba9876543210"
private let plan = #"{"version":1,"windows":[]}"#

private struct FakeFailure: Error, CustomStringConvertible {
    var description: String { marker }
}

private final class FakePort: ContextExchange {
    let code: String
    var prompt: String?
    var acceptsPlan = true
    var plans: [String] = []
    var closeCount = 0

    init(_ code: String) { self.code = code }

    func readPrompt() throws -> String {
        guard let prompt else { throw FakeFailure() }
        return prompt
    }

    func submit(_ plan: String) throws {
        guard acceptsPlan else { throw FakeFailure() }
        plans.append(plan)
    }

    func close() { closeCount += 1 }
}

/// Hands out prepared ports in order, then fails.
private final class Factory {
    let ports: [FakePort]
    var created = 0

    init(_ codes: String...) { ports = codes.map { FakePort($0) } }

    func make() throws -> any ContextExchange {
        guard created < ports.count else { throw FakeFailure() }
        created += 1
        return ports[created - 1]
    }

    func tools() -> ContextTools { ContextTools(makePort: { try self.make() }) }
}

private func call(
    _ tools: ContextTools, _ name: String, _ arguments: [String: Any] = [:]
) throws -> (text: String, isError: Bool) {
    let result = try #require(tools.call(name: name, arguments: arguments))
    let content = try #require(result["content"] as? [[String: String]])
    try #require(content.count == 1)
    return (try #require(content[0]["text"]), try #require(result["isError"] as? Bool))
}

struct ContextToolsTests {
    @Test func launchRequiresExactFlag() {
        #expect(OfflineServer.wantsContext([]) == false)
        #expect(OfflineServer.wantsContext(["--context"]) == true)
        for arguments in [["--Context"], ["--context", "x"], ["--context", "--context"], [""], ["unexpected"]] {
            #expect(OfflineServer.wantsContext(arguments) == nil)
        }
    }

    @Test func pairsOnlyOnDemandAndRevokesPreviousPort() throws {
        let factory = Factory(firstCode, secondCode)
        let tools = factory.tools()
        let early = try call(tools, "reprise_read_context")
        let earlyPlan = try call(tools, "reprise_propose", ["plan": plan])
        #expect(early.isError && earlyPlan.isError)
        #expect(factory.created == 0)

        let first = try call(tools, "reprise_pair")
        #expect(!first.isError && first.text.contains(firstCode))
        #expect(factory.ports[0].closeCount == 0)
        let second = try call(tools, "reprise_pair")
        #expect(!second.isError && second.text.contains(secondCode))
        #expect(factory.ports[0].closeCount == 1)

        // A failed pairing leaves no usable port.
        let third = try call(tools, "reprise_pair")
        #expect(third.isError && !third.text.contains(marker))
        #expect(factory.ports[1].closeCount == 1)
        let late = try call(tools, "reprise_propose", ["plan": plan])
        #expect(late.isError)
        #expect(factory.ports.allSatisfy { $0.plans.isEmpty })
    }

    @Test(arguments: ["", "0123456789ABCDEF", "0123456789abcde", "0123456789abcdefa", "0123456789abcdeg"])
    func refusesMalformedCode(_ code: String) throws {
        let factory = Factory(code)
        let tools = factory.tools()
        let result = try call(tools, "reprise_pair")
        #expect(result.isError)
        #expect(factory.ports[0].closeCount == 1)
    }

    @Test func readsPromptOncePublished() throws {
        let factory = Factory(firstCode)
        let tools = factory.tools()
        _ = try call(tools, "reprise_pair")
        let waiting = try call(tools, "reprise_read_context")
        #expect(waiting.isError && !waiting.text.contains(marker))

        factory.ports[0].prompt = "Syntetiskt underlag\n{}"
        let ready = try call(tools, "reprise_read_context")
        #expect(!ready.isError && ready.text == "Syntetiskt underlag\n{}")

        factory.ports[0].prompt = String(repeating: "a", count: ContextTools.maximumPromptBytes + 1)
        let oversized = try call(tools, "reprise_read_context")
        #expect(oversized.isError)
        #expect(factory.ports[0].closeCount == 0)
    }

    @Test func queuesExactPlanWithinLimit() throws {
        let factory = Factory(firstCode)
        let tools = factory.tools()
        _ = try call(tools, "reprise_pair")
        let largest = plan + String(repeating: " ", count: 16384 - plan.utf8.count)
        for text in [plan, largest] {
            let result = try call(tools, "reprise_propose", ["plan": text])
            #expect(!result.isError && result.text.contains("inte tillämpat"))
        }
        #expect(factory.ports[0].plans == [plan, largest])

        let invalid: [[String: Any]] = [
            [:], ["plan": ""], ["plan": largest + " "], ["plan": marker], ["plan": "[]"], ["plan": 1],
            ["plan": ["version": 1]], ["plan": plan, marker: marker],
        ]
        for arguments in invalid {
            let result = try call(tools, "reprise_propose", arguments)
            #expect(result.isError && !result.text.contains(marker))
        }
        #expect(factory.ports[0].plans.count == 2)

        factory.ports[0].acceptsPlan = false
        let refused = try call(tools, "reprise_propose", ["plan": plan])
        #expect(refused.isError && !refused.text.contains(marker))
    }

    @Test func extraArgumentsHaveNoEffect() throws {
        let factory = Factory(firstCode)
        let tools = factory.tools()
        for name in ["reprise_pair", "reprise_read_context"] {
            let result = try call(tools, name, [marker: marker])
            #expect(result.isError && !result.text.contains(marker))
        }
        #expect(factory.created == 0)
        let isUnknown = tools.call(name: "reprise_apply", arguments: [:]) == nil
        #expect(isUnknown)
    }

    @Test func closingRevokesOnce() throws {
        let factory = Factory(firstCode)
        let tools = factory.tools()
        _ = try call(tools, "reprise_pair")
        tools.close()
        tools.close()
        #expect(factory.ports[0].closeCount == 1)
        let result = try call(tools, "reprise_read_context")
        #expect(result.isError)
    }

    @Test func releasingToolsRevokes() throws {
        let factory = Factory(firstCode)
        var tools: ContextTools? = factory.tools()
        _ = try call(try #require(tools), "reprise_pair")
        tools = nil
        #expect(tools == nil)
        #expect(factory.ports[0].closeCount == 1)
    }
}

struct ContextSessionTests {
    private func send(_ session: inout OfflineSession, _ message: [String: Any]) throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: message)
        let reply = try #require(try session.reply(data))
        return try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
    }

    /// Returns the advertised server name.
    private func start(_ session: inout OfflineSession) throws -> String {
        let client: [String: Any] = ["name": "synthetic", "version": "1"]
        let params: [String: Any] = [
            "protocolVersion": "2025-11-25", "capabilities": [String: Any](), "clientInfo": client,
        ]
        let reply = try send(&session, ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": params])
        let note = Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)
        let silent = try session.reply(note) == nil
        #expect(silent)
        let result = try #require(reply["result"] as? [String: Any])
        let server = try #require(result["serverInfo"] as? [String: Any])
        return try #require(server["name"] as? String)
    }

    private func toolCall(_ id: Int, _ name: String) -> [String: Any] {
        let params: [String: Any] = ["name": name, "arguments": [String: Any]()]
        return ["jsonrpc": "2.0", "id": id, "method": "tools/call", "params": params]
    }

    private func errorCode(_ reply: [String: Any]) -> Int? {
        (reply["error"] as? [String: Any])?["code"] as? Int
    }

    @Test func defaultSessionHidesContextTools() throws {
        var session = OfflineSession()
        let name = try start(&session)
        #expect(name == "reprise-offline")
        for (id, tool) in ["reprise_pair", "reprise_read_context", "reprise_propose"].enumerated() {
            let reply = try send(&session, toolCall(id + 2, tool))
            let code = errorCode(reply)
            #expect(code == -32602)
        }
    }

    @Test func contextSessionListsToolsAndRejectsReplay() throws {
        let factory = Factory(firstCode, secondCode)
        var session = OfflineSession(context: factory.tools())
        let early = try send(&session, toolCall(0, "reprise_pair"))
        let earlyCode = errorCode(early)
        #expect(earlyCode == -32600)
        let name = try start(&session)
        #expect(name == "reprise-context")

        let listed = try send(&session, ["jsonrpc": "2.0", "id": 2, "method": "tools/list"])
        let result = try #require(listed["result"] as? [String: Any])
        let tools = try #require(result["tools"] as? [[String: Any]])
        let names = tools.compactMap { $0["name"] as? String }
        #expect(names == [
            "reprise_preview_layout", "reprise_configuration_schema",
            "reprise_pair", "reprise_read_context", "reprise_propose",
        ])
        let readOnly = tools.compactMap { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool }
        #expect(readOnly == [true, true, false, true, false])
        #expect(factory.created == 0)

        let paired = try send(&session, toolCall(3, "reprise_pair"))
        let pairedCode = errorCode(paired)
        #expect(pairedCode == nil)
        let replay = try send(&session, toolCall(3, "reprise_pair"))
        let replayCode = errorCode(replay)
        #expect(replayCode == -32600)
        #expect(factory.created == 1)
        #expect(factory.ports[0].closeCount == 0)
    }
}
