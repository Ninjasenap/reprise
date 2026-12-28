import Foundation
import Testing
@testable import RepriseCore

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = ContinuousClock.now

    func now() -> ContinuousClock.Instant { lock.withLock { instant } }
    func advance(by duration: Duration) { lock.withLock { instant = instant.advanced(by: duration) } }
}

/// Uses real local message ports inside the test process, with synthetic text only.
@Suite(.serialized)
struct ContextPortTests {
    private let secret = UUID()

    @Test func codeIsSixteenLowercaseHexDigits() throws {
        let port = try ContextPort()
        defer { port.close() }
        #expect(port.code.count == 16)
        #expect(port.code.allSatisfy { "0123456789abcdef".contains($0) })
    }

    @Test func roundTripDeliversPlanOnce() throws {
        let port = try ContextPort()
        defer { port.close() }
        #expect(throws: ContextPortError.notPublished) { try port.readPrompt() }
        #expect(throws: ContextPortError.notPublished) { try port.submit("plan") }

        try ContextPeer.publish("Underlag åäö", code: port.code, secret: secret)
        #expect(try port.readPrompt() == "Underlag åäö")
        #expect(throws: ContextPortError.pending) {
            try ContextPeer.take(code: port.code, secret: secret)
        }

        try port.submit("{\"plan\":\"åäö\"}")
        #expect(throws: ContextPortError.alreadySubmitted) { try port.submit("other") }
        #expect(throws: ContextPortError.alreadySubmitted) { try port.readPrompt() }
        #expect(try ContextPeer.take(code: port.code, secret: secret) == "{\"plan\":\"åäö\"}")

        #expect(throws: ContextPortError.ended) {
            try ContextPeer.take(code: port.code, secret: secret)
        }
        #expect(throws: ContextPortError.ended) {
            try ContextPeer.publish("again", code: port.code, secret: secret)
        }
        #expect(throws: ContextPortError.ended) { try port.submit("again") }
    }

    @Test func secondPublishKeepsTheFirst() throws {
        let port = try ContextPort()
        defer { port.close() }
        try ContextPeer.publish("first", code: port.code, secret: secret)
        #expect(throws: ContextPortError.alreadyPublished) {
            try ContextPeer.publish("second", code: port.code, secret: UUID())
        }
        #expect(try port.readPrompt() == "first")
    }

    @Test func wrongSecretNeitherTakesNorRevokes() throws {
        let port = try ContextPort()
        defer { port.close() }
        try ContextPeer.publish("prompt", code: port.code, secret: secret)
        #expect(throws: ContextPortError.refused) {
            try ContextPeer.take(code: port.code, secret: UUID())
        }
        try port.submit("plan")
        #expect(throws: ContextPortError.refused) {
            try ContextPeer.take(code: port.code, secret: UUID())
        }
        #expect(throws: ContextPortError.refused) {
            try ContextPeer.revoke(code: port.code, secret: UUID())
        }
        #expect(try ContextPeer.take(code: port.code, secret: secret) == "plan")
    }

    @Test(arguments: ["", "0123456789abcde", "0123456789abcdef0", "0123456789ABCDEF", "0123456789abcdeg"])
    func malformedCodeIsRejected(code: String) {
        #expect(throws: ContextPortError.invalidCode) {
            try ContextPeer.publish("prompt", code: code, secret: secret)
        }
    }

    @Test func unknownCodeIsUnreachable() throws {
        let port = try ContextPort()
        defer { port.close() }
        let first = port.code.hasPrefix("0") ? "1" : "0"
        let wrong = first + port.code.dropFirst()
        #expect(throws: ContextPortError.unreachable) {
            try ContextPeer.publish("prompt", code: wrong, secret: secret)
        }
        #expect(throws: ContextPortError.notPublished) { try port.readPrompt() }
    }

    @Test(arguments: [false, true])
    func revokeWipesAndRejectsAccess(afterSubmission: Bool) throws {
        let port = try ContextPort()
        defer { port.close() }
        try ContextPeer.publish("prompt", code: port.code, secret: secret)
        if afterSubmission { try port.submit("plan") }
        try ContextPeer.revoke(code: port.code, secret: secret)

        #expect(throws: ContextPortError.ended) { try port.readPrompt() }
        #expect(throws: ContextPortError.ended) { try port.submit("plan") }
        #expect(throws: ContextPortError.ended) {
            try ContextPeer.take(code: port.code, secret: secret)
        }
        #expect(throws: ContextPortError.ended) {
            try ContextPeer.publish("prompt", code: port.code, secret: secret)
        }
    }

    @Test func expiryEndsTheExchange() throws {
        let clock = TestClock()
        let port = try ContextPort(lifetime: .seconds(15 * 60), now: { clock.now() })
        defer { port.close() }
        try ContextPeer.publish("prompt", code: port.code, secret: secret)
        clock.advance(by: .seconds(15 * 60 - 1))
        #expect(try port.readPrompt() == "prompt")
        try port.submit("plan")

        clock.advance(by: .seconds(1))
        #expect(throws: ContextPortError.ended) {
            try ContextPeer.take(code: port.code, secret: secret)
        }
        #expect(throws: ContextPortError.ended) { try port.readPrompt() }
    }

    @Test func textLimitsCountBytes() throws {
        let port = try ContextPort()
        defer { port.close() }
        #expect(throws: ContextPortError.invalidText) {
            try ContextPeer.publish(" \n", code: port.code, secret: secret)
        }
        #expect(throws: ContextPortError.tooLarge) {
            try ContextPeer.publish(
                String(repeating: "å", count: 12 * 1024) + "a", code: port.code, secret: secret)
        }
        let prompt = String(repeating: "a", count: 24 * 1024)
        try ContextPeer.publish(prompt, code: port.code, secret: secret)
        #expect(try port.readPrompt() == prompt)

        #expect(throws: ContextPortError.invalidText) { try port.submit("") }
        #expect(throws: ContextPortError.tooLarge) {
            try port.submit(String(repeating: "a", count: 16 * 1024 + 1))
        }
        let plan = String(repeating: "b", count: 16 * 1024)
        try port.submit(plan)
        #expect(try ContextPeer.take(code: port.code, secret: secret) == plan)
    }

    @Test func closeWipesAndUnregisters() throws {
        let port = try ContextPort()
        try ContextPeer.publish("prompt", code: port.code, secret: secret)
        port.close()
        port.close()
        #expect(throws: ContextPortError.ended) { try port.readPrompt() }
        // The exact transport error depends on when the system drops the name.
        #expect(throws: ContextPortError.self) {
            try ContextPeer.take(code: port.code, secret: secret)
        }
    }
}
