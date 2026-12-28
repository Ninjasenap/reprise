import Foundation
import RepriseCore
import Testing
@testable import RepriseMCP

private let marker = "PRIVATE-MARKER-7F3A"
private let command = "Spara layout här 26/37/37 i två rader"
private let project = "6F9619FF-8B86-4D01-B42D-00CF4FC964FF"
private let initReply = #"{"id":1,"jsonrpc":"2.0","result":{"capabilities":{"tools":{"listChanged":false}},"#
    + #""protocolVersion":"2025-11-25","serverInfo":{"name":"reprise-offline","version":"1"}}}"#

private func request(_ id: Any, _ method: String, _ params: Any? = nil) -> [String: Any] {
    var message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
    if let params { message["params"] = params }
    return message
}

private func initialize(_ id: Any = 1, version: String = "2025-11-25") -> [String: Any] {
    let client: [String: Any] = ["name": "synthetic", "version": "1"]
    let params: [String: Any] = ["protocolVersion": version, "capabilities": [String: Any](), "clientInfo": client]
    return request(id, "initialize", params)
}

private func call(_ id: Any, _ name: String, _ arguments: [String: Any] = [:]) -> [String: Any] {
    let params: [String: Any] = ["name": name, "arguments": arguments]
    return request(id, "tools/call", params)
}

private func previewArguments() -> [String: Any] {
    ["command": command, "project": project, "revision": 3, "width": 5120, "height": 1440, "version": 1]
}

/// `id` is a JSON literal, so strings include their quotes.
private func failure(_ code: Int, _ text: String, id: String? = nil) -> String {
    let idPart = id.map { "\"id\":\($0)," } ?? ""
    return "{\"error\":{\"code\":\(code),\"message\":\"\(text)\"},\(idPart)\"jsonrpc\":\"2.0\"}"
}

private func pong(_ id: String) -> String { "{\"id\":\(id),\"jsonrpc\":\"2.0\",\"result\":{}}" }

private struct Client {
    var session = OfflineSession()

    static func ready() throws -> Client {
        var client = Client()
        try client.check(initialize(), initReply)
        try client.check(["jsonrpc": "2.0", "method": "notifications/initialized"], nil)
        return client
    }

    mutating func send(_ message: [String: Any]) throws -> String? {
        let data = try JSONSerialization.data(withJSONObject: message)
        return try session.reply(data).map { String(decoding: $0, as: UTF8.self) }
    }

    mutating func check(
        _ message: [String: Any], _ expected: String?, at location: SourceLocation = #_sourceLocation
    ) throws {
        let actual = try send(message)
        #expect(actual == expected, sourceLocation: location)
    }

    mutating func result(_ message: [String: Any]) throws -> [String: Any] {
        let text = try #require(try send(message))
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        return try #require(object?["result"] as? [String: Any])
    }

    mutating func contentText(_ message: [String: Any]) throws -> String {
        let result = try result(message)
        let isError = try #require(result["isError"] as? Bool)
        #expect(!isError)
        let content = try #require(result["content"] as? [[String: Any]])
        #expect(content.count == 1)
        let type = content.first?["type"] as? String
        #expect(type == "text")
        return try #require(content.first?["text"] as? String)
    }
}

struct OfflineSessionTests {
    @Test func lifecycleGatesTools() throws {
        var client = Client()
        try client.check(request("p", "ping"), pong("\"p\""))
        try client.check(request(0, "tools/list"), failure(-32600, "Session not initialized", id: "0"))
        try client.check(["jsonrpc": "2.0", "method": "notifications/initialized"], nil)
        try client.check(initialize(), initReply)
        try client.check(initialize(2), failure(-32600, "Session already initialized", id: "2"))
        let badParams: [String: Any] = ["extra": 1]
        try client.check(["jsonrpc": "2.0", "method": "notifications/initialized", "params": badParams], nil)
        try client.check(["jsonrpc": "1.0", "method": "notifications/initialized"], nil)
        try client.check(["jsonrpc": "2.0", "method": "notifications/unknown"], nil)
        let early = call(3, "reprise_configuration_schema")
        try client.check(early, failure(-32600, "Session not initialized", id: "3"))
        try client.check(["jsonrpc": "2.0", "method": "notifications/initialized"], nil)
        let tools = try client.result(request(4, "tools/list"))["tools"] as? [[String: Any]]
        let names = (tools ?? []).compactMap { $0["name"] as? String }.sorted()
        #expect(names == ["reprise_configuration_schema", "reprise_preview_layout"])
        try client.check(initialize(5), failure(-32600, "Session already initialized", id: "5"))
        try client.check(request(6, "ping"), pong("6"))
    }

    @Test func negotiatesProtocolAfterInvalidAttempt() throws {
        var client = Client()
        try client.check(initialize(0, version: ""), failure(-32602, "Invalid params", id: "0"))
        try client.check(initialize(version: "2024-11-05"), initReply)
    }

    @Test func toolTextMatchesCore() throws {
        var client = try Client.ready()
        let schema = try client.contentText(call(2, "reprise_configuration_schema"))
        let schemaData = try ConfigurationSchema.encoded(singleProject: true)
        #expect(schema == String(decoding: schemaData, as: UTF8.self))
        let preview = try client.contentText(call(3, "reprise_preview_layout", previewArguments()))
        let data = try JSONSerialization.data(withJSONObject: previewArguments())
        let core = try #require(LayoutPreviewRequest(data))
        let value = try #require(LayoutPreview(core))
        let previewData = try value.encoded()
        #expect(preview == String(decoding: previewData, as: UTF8.self))
    }

    @Test func exposesNoChangeOrFileOperations() throws {
        var client = try Client.ready()
        for name in ["reprise_apply_layout", "reprise_save_layout", "read_file", "write_file"] {
            try client.check(call(name, name), failure(-32602, "Unknown tool", id: "\"\(name)\""))
        }
        for method in ["resources/read", "resources/list", "unknown"] {
            try client.check(request(method, method), failure(-32601, "Method not found", id: "\"\(method)\""))
        }
    }

    @Test func rejectionsNeverEchoPrivateInput() throws {
        var client = try Client.ready()
        var extra = previewArguments(), badCommand = previewArguments()
        extra[marker] = marker
        badCommand["command"] = marker
        let secret: [String: Any] = [marker: marker]
        let messages: [[String: Any]] = [
            request(2, marker), request(3, "ping", secret), call(4, marker),
            call(5, "reprise_preview_layout", extra), call(6, "reprise_preview_layout", badCommand),
            call(7, "reprise_configuration_schema", secret), request("\(marker)\n", "ping"),
        ]
        for message in messages {
            let reply = try #require(try client.send(message))
            #expect(!reply.contains(marker))
        }
    }

    @Test func validatesIDsAndEnvelopes() throws {
        var client = Client()
        try client.check(request(1, "ping"), pong("1"))
        try client.check(request("1", "ping"), pong("\"1\""))
        try client.check(request(1, "ping"), failure(-32600, "Request ID already used", id: "1"))
        try client.check(request("1", "ping"), failure(-32600, "Request ID already used", id: "\"1\""))
        try client.check(request(9_007_199_254_740_991, "ping"), pong("9007199254740991"))
        let longest = String(repeating: "a", count: 128)
        try client.check(request(longest, "ping"), pong("\"\(longest)\""))
        let invalid: [Any] = [NSNull(), true, 1.5, [1], ["a": 1], 9_007_199_254_740_992, longest + "a", "a\n"]
        for id in invalid { try client.check(request(id, "ping"), failure(-32600, "Invalid request")) }
        try client.check(["jsonrpc": "2.0"], failure(-32600, "Invalid request"))
        try client.check(["jsonrpc": "1.0", "id": 2, "method": "ping"], failure(-32600, "Invalid request", id: "2"))
        try client.check(["jsonrpc": "2.0", "id": 3, "method": 4], failure(-32600, "Invalid request", id: "3"))
        try client.check(request(3, "ping"), failure(-32600, "Request ID already used", id: "3"))
        try client.check(request(4, "ping", [1]), failure(-32602, "Invalid params", id: "4"))
        for raw in ["{", "[]"] {
            let reply = try client.session.reply(Data(raw.utf8))
            #expect(reply == Data(failure(-32700, "Parse error").utf8))
        }
    }

    @Test func taskMetadataDoesNotCreateBackgroundWork() throws {
        var client = try Client.ready()
        let params: [String: Any] = [
            "name": "reprise_configuration_schema", "task": ["ttl": 2000],
        ]
        let text = try client.contentText(request(2, "tools/call", params))
        let schema = try ConfigurationSchema.encoded(singleProject: true)
        #expect(text == String(decoding: schema, as: UTF8.self))
        try client.check(request(3, "tasks/list"), failure(-32601, "Method not found", id: "3"))
    }

    @Test func capsRetainedIDs() throws {
        var client = Client()
        for id in 0..<1024 {
            #expect(!client.session.isExhausted)
            try client.check(request(id, "ping"), pong("\(id)"))
        }
        #expect(client.session.isExhausted)
        try client.check(request(1024, "ping"), failure(-32600, "Session request limit reached", id: "1024"))
        try client.check(request(0, "ping"), failure(-32600, "Request ID already used", id: "0"))
    }
}
