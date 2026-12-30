import CoreFoundation
import Foundation
import RepriseCore

/// One bounded JSON-RPC session. Only protocol state and request IDs survive between lines.
struct OfflineSession {
    private static let protocolVersion = "2025-11-25"
    private static let maxRetainedIDs = 1024
    private static let maxIDBytes = 128
    static let maxSafeInteger = MCPBounds.maxSafeInteger

    private enum Phase { case new, initializing, ready }

    private struct RequestID {
        let value: Any
        let key: Data

        init?(_ raw: Any) {
            if let string = raw as? String {
                guard string.utf8.count <= OfflineSession.maxIDBytes,
                      !string.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
                else { return nil }
                value = string
                key = Data("s\(string)".utf8)
            } else if let number = raw as? NSNumber {
                guard CFGetTypeID(number) != CFBooleanGetTypeID(),
                      !CFNumberIsFloatType(number),
                      let integer = Int64(exactly: number),
                      (-OfflineSession.maxSafeInteger...OfflineSession.maxSafeInteger).contains(integer)
                else { return nil }
                value = integer
                key = Data("i\(integer)".utf8)
            } else {
                return nil
            }
        }
    }

    private struct Failure: Error {
        let code: Int
        let message: String

        static let parse = Failure(code: -32700, message: "Parse error")
        static let request = Failure(code: -32600, message: "Invalid request")
        static let tooLarge = Failure(code: -32600, message: "Request too large")
        static let reusedID = Failure(code: -32600, message: "Request ID already used")
        static let limit = Failure(code: -32600, message: "Session request limit reached")
        static let notReady = Failure(code: -32600, message: "Session not initialized")
        static let alreadyInitialized = Failure(code: -32600, message: "Session already initialized")
        static let method = Failure(code: -32601, message: "Method not found")
        static let params = Failure(code: -32602, message: "Invalid params")
        static let unknownTool = Failure(code: -32602, message: "Unknown tool")
        static let `internal` = Failure(code: -32603, message: "Internal error")
    }

    private var phase = Phase.new
    private var usedIDs = Set<Data>()
    /// Present only when the process was started with `--context`.
    private let context: ContextTools?
    /// Present only when the process was started with `--control`. Such a session lasts as long as its client, so
    /// it keeps no request IDs, and it tolerates fields that later protocol versions add.
    private let control: ControlTools?
    private var client = ""

    init(context: ContextTools? = nil, control: ControlTools? = nil) {
        self.context = context
        self.control = control
    }

    var isExhausted: Bool { control == nil && usedIDs.count >= Self.maxRetainedIDs }

    /// The answer to a line that never became a message. Nil in the modes that end at such a line. A control
    /// session goes on instead, because its client would lose every tool until it was restarted.
    var recovery: ((MessageLines.Defect) -> Data?)? {
        guard control != nil else { return nil }
        return { try? Self.encode($0 == .tooLong ? .tooLarge : .parse, id: nil) }
    }

    mutating func reply(_ data: Data) throws -> Data? {
        guard let message = MessageObject.decode(data) else {
            return try Self.encode(.parse, id: nil)
        }
        if message["id"] == nil, let method = message["method"] as? String {
            receiveNotification(method, message)
            return nil
        }
        let id = message["id"].flatMap { RequestID($0) }
        do {
            guard let id else { throw Failure.request }
            guard !usedIDs.contains(id.key) else { throw Failure.reusedID }
            guard !isExhausted else { throw Failure.limit }
            if control == nil { usedIDs.insert(id.key) }
            guard Self.validEnvelope(message), let method = message["method"] as? String else {
                throw Failure.request
            }
            let result = try handle(method, message)
            return try Self.encode(["jsonrpc": "2.0", "id": id.value, "result": result])
        } catch let failure as Failure {
            return try Self.encode(failure, id: id)
        } catch {
            return try Self.encode(.internal, id: id)
        }
    }

    private mutating func receiveNotification(_ method: String, _ message: [String: Any]) {
        guard method == "notifications/initialized", phase == .initializing else { return }
        // A control session takes the notification whatever else it carries. Without it, every later request
        // would be refused for as long as the client runs.
        guard control != nil || (Self.validEnvelope(message) && (try? Self.params(message, allowing: [])) != nil)
        else { return }
        phase = .ready
    }

    private mutating func handle(_ method: String, _ message: [String: Any]) throws -> [String: Any] {
        switch method {
        case "initialize" where control != nil:
            return try initializeControl(message)
        case "ping" where control != nil:
            return [:]
        case "tools/list" where control != nil:
            guard phase == .ready else { throw Failure.notReady }
            return ["tools": ControlTools.list]
        case "tools/call" where control != nil:
            guard phase == .ready else { throw Failure.notReady }
            guard let params = message["params"] as? [String: Any], let name = params["name"] as? String,
                  let arguments = (params["arguments"] ?? [String: Any]()) as? [String: Any]
            else { throw Failure.params }
            guard let result = control?.call(name: name, arguments: arguments, client: client)
            else { throw Failure.unknownTool }
            return result
        case "initialize":
            guard phase == .new else { throw Failure.alreadyInitialized }
            let params = try Self.params(message, allowing: ["protocolVersion", "capabilities", "clientInfo"])
            guard let version = params["protocolVersion"] as? String, !version.isEmpty,
                  params["capabilities"] is [String: Any],
                  let client = params["clientInfo"] as? [String: Any], Self.validClient(client)
            else { throw Failure.params }
            phase = .initializing
            return [
                "protocolVersion": Self.protocolVersion,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": context == nil ? "reprise-offline" : "reprise-context", "version": "1"],
            ]
        case "ping":
            _ = try Self.params(message, allowing: [])
            return [:]
        case "tools/list":
            guard phase == .ready else { throw Failure.notReady }
            _ = try Self.params(message, allowing: [])
            return ["tools": OfflineTools.list + (context == nil ? [] : ContextTools.list)]
        case "tools/call":
            guard phase == .ready else { throw Failure.notReady }
            // The adapter advertises no task capability. Run the call synchronously.
            let params = try Self.params(message, allowing: ["name", "arguments", "task"])
            guard let name = params["name"] as? String, !name.isEmpty,
                  let arguments = (params["arguments"] ?? [String: Any]()) as? [String: Any]
            else { throw Failure.params }
            guard let result = try OfflineTools.call(name: name, arguments: arguments)
                ?? context?.call(name: name, arguments: arguments) else {
                throw Failure.unknownTool
            }
            return result
        default:
            throw Failure.method
        }
    }

    /// Newest first. 2025-03-26 is left out, because it obliges a server to accept batches and this one answers
    /// an array with an error.
    private static let controlVersions = ["2025-11-25", "2025-06-18", "2024-11-05"]

    /// The asked revision if it is offered. Otherwise the newest offered one that is older, which a client is more
    /// likely to know than a newer one, and failing that the latest.
    private static func controlVersion(for asked: String) -> String {
        controlVersions.first { $0 <= asked } ?? protocolVersion
    }

    private mutating func initializeControl(_ message: [String: Any]) throws -> [String: Any] {
        guard phase == .new else { throw Failure.alreadyInitialized }
        guard let params = message["params"] as? [String: Any], let asked = params["protocolVersion"] as? String
        else { throw Failure.params }
        let info = params["clientInfo"] as? [String: Any]
        client = info?["title"] as? String ?? info?["name"] as? String ?? ""
        phase = .initializing
        return [
            "protocolVersion": Self.controlVersion(for: asked),
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "reprise", "title": "Reprise", "version": "1"],
            "instructions": ControlTools.instructions,
        ]
    }

    private static func validEnvelope(_ message: [String: Any]) -> Bool {
        message["jsonrpc"] as? String == "2.0"
            && Set(message.keys).isSubset(of: ["jsonrpc", "id", "method", "params"])
    }

    private static func validClient(_ client: [String: Any]) -> Bool {
        guard (client["name"] as? String)?.isEmpty == false,
              (client["version"] as? String)?.isEmpty == false else { return false }
        return client.allSatisfy { key, value in
            switch key {
            case "name", "version", "title", "description", "websiteUrl": value is String
            case "icons": value is [[String: Any]]
            default: false
            }
        }
    }

    private static func params(_ message: [String: Any], allowing keys: Set<String>) throws -> [String: Any] {
        guard let raw = message["params"] else { return [:] }
        guard let params = raw as? [String: Any],
              Set(params.keys).isSubset(of: keys.union(["_meta"])),
              params["_meta"].map({ $0 is [String: Any] }) ?? true
        else { throw Failure.params }
        return params
    }

    private static func encode(_ failure: Failure, id: RequestID?) throws -> Data {
        var object: [String: Any] = ["jsonrpc": "2.0", "error": ["code": failure.code, "message": failure.message]]
        if let id { object["id"] = id.value }
        return try encode(object)
    }

    private static func encode(_ object: [String: Any]) throws -> Data {
        guard JSONSerialization.isValidJSONObject(object) else { throw Failure.internal }
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}
