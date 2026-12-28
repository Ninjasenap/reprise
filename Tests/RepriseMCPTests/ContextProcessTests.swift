import CoreFoundation
import Darwin
import Foundation
import RepriseCore
import Testing
@testable import RepriseMCP

private let binaryKey = "REPRISE_CONTEXT_TEST_BINARY"
private let binaryPath = ProcessInfo.processInfo.environment[binaryKey] ?? ""

private enum ChildFailure: Error { case deadline, closed, io(Int32), oversized }

/// One synthetic stdio child. Every wait is bounded, and a watchdog kills the child at the
/// deadline so a local peer call waiting on it is released as well.
private final class Child {
    private static let seconds = 20
    private static let maxReply = 1 << 20

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let deadline = ContinuousClock.now + .seconds(Child.seconds)
    private let watchdog: DispatchWorkItem
    private var buffer = Data()
    private var nextID = 1

    init(arguments: [String]) throws {
        process.executableURL = URL(fileURLWithPath: binaryPath)
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let pid = process.processIdentifier
        watchdog = DispatchWorkItem { _ = kill(pid, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(Child.seconds), execute: watchdog)
        // A child that exits early must fail the write, not signal the test runner.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    /// Safe to call after a normal shutdown.
    func stop() {
        if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
        watchdog.cancel()
    }

    func initialize() throws -> [String: Any] {
        let client: [String: Any] = ["name": "synthetic", "version": "1"]
        let reply = try request("initialize", [
            "protocolVersion": "2025-11-25", "capabilities": [String: Any](), "clientInfo": client,
        ])
        try send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        return try #require(reply["result"] as? [String: Any])
    }

    func tools() throws -> [[String: Any]] {
        let result = try #require(try request("tools/list")["result"] as? [String: Any])
        return try #require(result["tools"] as? [[String: Any]])
    }

    func call(_ name: String, _ arguments: [String: Any] = [:]) throws -> [String: Any] {
        try request("tools/call", ["name": name, "arguments": arguments])
    }

    func callText(_ name: String, _ arguments: [String: Any] = [:]) throws -> String {
        let result = try #require(try call(name, arguments)["result"] as? [String: Any])
        #expect(result["isError"] as? Bool != true, "\(name) reported an error")
        let content = try #require(result["content"] as? [[String: Any]])
        return content.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    /// Ends input and requires a clean exit before the deadline.
    func shutdown() throws {
        try input.fileHandleForWriting.close()
        while process.isRunning {
            guard ContinuousClock.now < deadline else { throw ChildFailure.deadline }
            usleep(10_000)
        }
        watchdog.cancel()
        #expect(process.terminationReason == .exit)
        #expect(process.terminationStatus == 0)
    }

    private func request(_ method: String, _ params: [String: Any]? = nil) throws -> [String: Any] {
        let id = nextID
        nextID += 1
        var message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if let params { message["params"] = params }
        try send(message)
        let line = try readLine()
        let reply = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
        #expect(reply["jsonrpc"] as? String == "2.0")
        #expect(reply["id"] as? Int == id)
        return reply
    }

    private func send(_ message: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: message)
        try input.fileHandleForWriting.write(contentsOf: data + [0x0A])
    }

    private func readLine() throws -> Data {
        let descriptor = output.fileHandleForReading.fileDescriptor
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            if let end = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[..<end])
                buffer = Data(buffer[(end + 1)...])
                return line
            }
            guard buffer.count <= Self.maxReply else { throw ChildFailure.oversized }
            guard ContinuousClock.now < deadline else { throw ChildFailure.deadline }
            var state = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&state, 1, 100)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { throw ChildFailure.io(errno) }
            let count = read(descriptor, &chunk, chunk.count)
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw ChildFailure.io(errno) }
            guard count > 0 else { throw ChildFailure.closed }
            buffer.append(contentsOf: chunk[..<count])
        }
    }
}

private func pairingCode(in text: String) throws -> String {
    let hex = Set("0123456789abcdef")
    let words = text.split { !$0.isLetter && !$0.isNumber }
    let codes = Set(words.filter { $0.count == 16 && $0.allSatisfy(hex.contains) }.map(String.init))
    #expect(codes.count == 1)
    return try #require(codes.first)
}

private func canonical(_ tools: [[String: Any]]) throws -> Data {
    try JSONSerialization.data(withJSONObject: tools, options: [.sortedKeys])
}

/// Opt-in: set REPRISE_CONTEXT_TEST_BINARY to an absolute path of a locally built reprise-mcp.
@Suite(.enabled(if: !binaryPath.isEmpty), .serialized, .timeLimit(.minutes(1)))
struct ContextProcessTests {
    private let marker = "SYNTHETIC-CONTEXT-\(UUID().uuidString)"
    private let plan = #"{"synthetic":"plan-26-37-37","version":1}"#
    private let secret = UUID()

    /// Requires a tool error, not a protocol error, and no shared content in it.
    private func expectRefusal(_ child: Child, _ name: String, _ arguments: [String: Any] = [:]) throws {
        let reply = try child.call(name, arguments)
        let result = try #require(reply["result"] as? [String: Any])
        #expect(result["isError"] as? Bool == true, "\(name) did not report an error")
        let data = try JSONSerialization.data(withJSONObject: reply)
        #expect(!String(decoding: data, as: UTF8.self).contains(marker))
    }

    /// Bypasses the checks in `ContextPeer` and returns the status byte from the child.
    private func rawStatus(code: String, operation: Int32, bytes: Int) throws -> UInt8 {
        let name = "se.ninjasenap.Reprise.context." + code
        let remote = try #require(CFMessagePortCreateRemote(nil, name as CFString))
        var response: Unmanaged<CFData>?
        let result = CFMessagePortSendRequest(
            remote, operation, Data(repeating: 0x61, count: bytes) as CFData,
            1, 1, "se.ninjasenap.Reprise.context.test" as CFString, &response)
        let data = response?.takeRetainedValue()
        #expect(result == Int32(kCFMessagePortSuccess))
        let reply = try #require(data) as Data
        #expect(reply.count == 1)
        return try #require(reply.first)
    }

    @Test func pairsReadsAndProposesOnceAcrossProcesses() throws {
        let child = try Child(arguments: ["--context"])
        defer { child.stop() }

        let initialized = try child.initialize()
        #expect(initialized["protocolVersion"] as? String == "2025-11-25")
        let names = Set(try child.tools().compactMap { $0["name"] as? String })
        #expect(names.isSuperset(of: ["reprise_pair", "reprise_read_context", "reprise_propose"]))

        let code = try pairingCode(in: child.callText("reprise_pair"))
        defer { try? ContextPeer.revoke(code: code, secret: secret) }
        try ContextPeer.publish("Syntetisk kontext \(marker)", code: code, secret: secret)
        let context = try child.callText("reprise_read_context")
        #expect(context.contains(marker))

        // Malformed plans are refused and do not use up the single submission.
        try expectRefusal(child, "reprise_propose", ["plan": "synthetic, not JSON"])
        try expectRefusal(child, "reprise_propose", ["plan": "[1]"])
        try expectRefusal(child, "reprise_propose", ["plan": plan, "extra": true])
        #expect(throws: ContextPortError.pending) {
            _ = try ContextPeer.take(code: code, secret: secret)
        }

        _ = try child.callText("reprise_propose", ["plan": plan])
        try expectRefusal(child, "reprise_propose", ["plan": plan])
        try expectRefusal(child, "reprise_read_context")
        #expect(throws: ContextPortError.refused) {
            _ = try ContextPeer.take(code: code, secret: UUID())
        }
        let taken = try ContextPeer.take(code: code, secret: secret)
        #expect(taken == plan)

        // Taking the plan ends the pairing, so every later use fails, including revocation.
        #expect(throws: ContextPortError.ended) {
            _ = try ContextPeer.take(code: code, secret: secret)
        }
        #expect(throws: ContextPortError.ended) {
            try ContextPeer.revoke(code: code, secret: secret)
        }
        #expect(throws: ContextPortError.ended) {
            try ContextPeer.publish("Syntetisk kontext \(marker)", code: code, secret: secret)
        }
        try expectRefusal(child, "reprise_read_context")
        try expectRefusal(child, "reprise_propose", ["plan": plan])

        try child.shutdown()
    }

    @Test func revocationBeforeReadEndsTheExchange() throws {
        let child = try Child(arguments: ["--context"])
        defer { child.stop() }
        _ = try child.initialize()
        let code = try pairingCode(in: child.callText("reprise_pair"))
        try ContextPeer.publish("Syntetisk kontext \(marker)", code: code, secret: secret)
        #expect(throws: ContextPortError.refused) {
            try ContextPeer.revoke(code: code, secret: UUID())
        }
        try ContextPeer.revoke(code: code, secret: secret)

        try expectRefusal(child, "reprise_read_context")
        try expectRefusal(child, "reprise_propose", ["plan": plan])
        #expect(throws: ContextPortError.ended) {
            _ = try ContextPeer.take(code: code, secret: secret)
        }
        #expect(throws: ContextPortError.ended) {
            try ContextPeer.publish("Syntetisk kontext \(marker)", code: code, secret: secret)
        }

        try child.shutdown()
    }

    @Test func malformedRequestsLeaveThePairingUsable() throws {
        let child = try Child(arguments: ["--context"])
        defer { child.stop() }
        _ = try child.initialize()
        let code = try pairingCode(in: child.callText("reprise_pair"))
        defer { try? ContextPeer.revoke(code: code, secret: secret) }

        #expect(throws: ContextPortError.invalidCode) {
            try ContextPeer.publish("Syntetisk kontext \(marker)", code: code.uppercased() + "0", secret: secret)
        }
        // Operation 1 publishes. A request holds 16 secret bytes and at most 24 KiB of text.
        let limit = 16 + 24 * 1024
        #expect(try rawStatus(code: code, operation: 1, bytes: limit + 1) == ContextPortError.tooLarge.rawValue)
        #expect(try rawStatus(code: code, operation: 1, bytes: 15) == ContextPortError.refused.rawValue)
        #expect(try rawStatus(code: code, operation: 99, bytes: 16) == ContextPortError.refused.rawValue)
        try expectRefusal(child, "reprise_read_context")

        try ContextPeer.publish("Syntetisk kontext \(marker)", code: code, secret: secret)
        #expect(try child.callText("reprise_read_context").contains(marker))

        try child.shutdown()
    }

    @Test func defaultProcessKeepsOfflineTools() throws {
        let child = try Child(arguments: [])
        defer { child.stop() }

        let initialized = try child.initialize()
        let server = initialized["serverInfo"] as? [String: Any]
        #expect(server?["name"] as? String == "reprise-offline")
        let tools = try child.tools()
        #expect(tools.compactMap { $0["name"] as? String }
            == ["reprise_preview_layout", "reprise_configuration_schema"])
        let actual = try canonical(tools)
        let expected = try canonical(OfflineTools.list)
        #expect(actual == expected)
        let error = try child.call("reprise_pair")["error"] as? [String: Any]
        #expect(error?["code"] as? Int == -32602)

        try child.shutdown()
    }
}
