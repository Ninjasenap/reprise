import CoreFoundation
import Foundation

/// Failures shared by both ends. Raw values are the reply status byte; zero means success.
package enum ContextPortError: UInt8, LocalizedError {
    case invalidCode = 1
    case invalidText
    case tooLarge
    case notPublished
    case alreadyPublished
    case pending
    case alreadySubmitted
    case refused
    case ended
    case unreachable
    /// The request may have been applied even though no reply arrived in time.
    case noReply

    package var errorDescription: String? {
        switch self {
        case .invalidCode: "Kopplingskoden är ogiltig."
        case .invalidText: "Innehållet är tomt eller ogiltigt."
        case .tooLarge: "Innehållet är för stort."
        case .notPublished: "Inget underlag har delats ännu."
        case .alreadyPublished: "Ett underlag har redan delats med den här koden."
        case .pending: "Assistenten har inte lämnat något förslag ännu."
        case .alreadySubmitted: "Ett förslag har redan lämnats."
        case .refused: "Begäran nekades."
        case .ended: "Kopplingen är avslutad. Skapa en ny kod."
        case .unreachable: "Assistentens koppling kunde inte nås."
        case .noReply: "Assistentens koppling svarade inte i tid. Skapa en ny kod."
        }
    }
}

private enum ContextWire {
    enum Operation: Int32 {
        case publish = 1, take, revoke
    }

    static let namePrefix = "se.ninjasenap.Reprise.context."
    static let replyMode = "se.ninjasenap.Reprise.context.reply"
    static let promptLimit = 24 * 1024
    static let planLimit = 16 * 1024
    static let secretLength = 16
    static let requestLimit = secretLength + promptLimit
    /// One status byte followed by the plan.
    static let replyLimit = 1 + planLimit
    // The sum is the upper bound for one exchange.
    static let sendTimeout: CFTimeInterval = 0.1
    static let replyTimeout: CFTimeInterval = 0.4

    static func validate(_ text: String, limit: Int) throws {
        guard text.utf8.count <= limit else { throw ContextPortError.tooLarge }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ContextPortError.invalidText
        }
    }

    static func decode(_ bytes: some Sequence<UInt8>) throws -> String {
        guard let text = String(bytes: bytes, encoding: .utf8) else {
            throw ContextPortError.invalidText
        }
        return text
    }

    static func portName(_ code: String) throws -> String {
        guard code.utf8.count == 16, code.utf8.allSatisfy({ byte in
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
                || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
        }) else { throw ContextPortError.invalidCode }
        return namePrefix + code
    }

    /// Skips the fixed version and variant bits of a version 4 UUID, leaving 64 random bits.
    static func randomCode() -> String {
        let hex = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        return String(hex.prefix(8) + hex.suffix(8))
    }
}

/// Every transition happens under the lock. Leaving a phase drops the text it held.
private final class ContextState: @unchecked Sendable {
    private enum Phase {
        case waiting
        case published(prompt: String, secret: [UInt8])
        case submitted(plan: String, secret: [UInt8])
        case ended
    }

    private let lock = NSLock()
    private let now: @Sendable () -> ContinuousClock.Instant
    private let deadline: ContinuousClock.Instant
    private var phase = Phase.waiting

    init(lifetime: Duration, now: @escaping @Sendable () -> ContinuousClock.Instant) {
        self.now = now
        deadline = now().advanced(by: lifetime)
    }

    func end() {
        lock.withLock { phase = .ended }
    }

    func expireIfDue() {
        lock.withLock { expireLocked() }
    }

    func readPrompt() throws -> String {
        try lock.withLock {
            expireLocked()
            switch phase {
            case .waiting: throw ContextPortError.notPublished
            case .published(let prompt, _): return prompt
            case .submitted: throw ContextPortError.alreadySubmitted
            case .ended: throw ContextPortError.ended
            }
        }
    }

    func submit(_ plan: String) throws {
        try ContextWire.validate(plan, limit: ContextWire.planLimit)
        try lock.withLock {
            expireLocked()
            switch phase {
            case .waiting: throw ContextPortError.notPublished
            case .published(_, let secret): phase = .submitted(plan: plan, secret: secret)
            case .submitted: throw ContextPortError.alreadySubmitted
            case .ended: throw ContextPortError.ended
            }
        }
    }

    /// Request: 16 secret bytes followed by UTF-8 text. Reply: a status byte followed by UTF-8 text.
    func reply(to message: Int32, request: [UInt8]) -> Data {
        do {
            return Data([0]) + Data(try handle(message, request: request).utf8)
        } catch {
            return Data([(error as? ContextPortError ?? .refused).rawValue])
        }
    }

    private func handle(_ message: Int32, request: [UInt8]) throws -> String {
        guard let operation = ContextWire.Operation(rawValue: message),
              request.count >= ContextWire.secretLength else { throw ContextPortError.refused }
        let secret = Array(request.prefix(ContextWire.secretLength))
        let body = request.dropFirst(ContextWire.secretLength)

        switch operation {
        case .publish:
            guard body.count <= ContextWire.promptLimit else { throw ContextPortError.tooLarge }
            let prompt = try ContextWire.decode(body)
            try ContextWire.validate(prompt, limit: ContextWire.promptLimit)
            try publish(prompt, secret: secret)
            return ""
        case .take:
            guard body.isEmpty else { throw ContextPortError.refused }
            return try take(secret: secret)
        case .revoke:
            guard body.isEmpty else { throw ContextPortError.refused }
            try revoke(secret: secret)
            return ""
        }
    }

    private func publish(_ prompt: String, secret: [UInt8]) throws {
        try lock.withLock {
            expireLocked()
            switch phase {
            case .waiting: phase = .published(prompt: prompt, secret: secret)
            case .published, .submitted: throw ContextPortError.alreadyPublished
            case .ended: throw ContextPortError.ended
            }
        }
    }

    private func take(secret: [UInt8]) throws -> String {
        try lock.withLock {
            expireLocked()
            switch phase {
            case .waiting:
                throw ContextPortError.notPublished
            case .published(_, let expected):
                throw expected == secret ? ContextPortError.pending : ContextPortError.refused
            case .submitted(let plan, let expected):
                guard expected == secret else { throw ContextPortError.refused }
                phase = .ended
                return plan
            case .ended:
                throw ContextPortError.ended
            }
        }
    }

    private func revoke(secret: [UInt8]) throws {
        try lock.withLock {
            expireLocked()
            switch phase {
            case .waiting:
                throw ContextPortError.notPublished
            case .published(_, let expected), .submitted(_, let expected):
                guard expected == secret else { throw ContextPortError.refused }
                phase = .ended
            case .ended:
                throw ContextPortError.ended
            }
        }
    }

    private func expireLocked() {
        if now() >= deadline { phase = .ended }
    }
}

/// One in-memory exchange, hosted by the opt-in MCP process. Create a new instance per pairing code.
///
/// The prompt can be read until a plan is submitted, then it is dropped. The lifetime starts at
/// creation and is never extended. The app's secret is never available through this type.
package final class ContextPort: @unchecked Sendable {
    package let code: String
    private let state: ContextState
    private let port: CFMessagePort

    package convenience init() throws {
        try self.init(lifetime: .seconds(15 * 60), now: { ContinuousClock.now })
    }

    /// Clock injection for tests.
    init(lifetime: Duration, now: @escaping @Sendable () -> ContinuousClock.Instant) throws {
        let code = ContextWire.randomCode()
        let name = try ContextWire.portName(code)
        let state = ContextState(lifetime: lifetime, now: now)
        // Core Foundation retains the state for the port's lifetime and around each callback.
        var context = CFMessagePortContext(
            version: 0,
            info: Unmanaged.passUnretained(state).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                _ = Unmanaged<ContextState>.fromOpaque(info).retain()
                return info
            },
            release: { info in
                guard let info else { return }
                Unmanaged<ContextState>.fromOpaque(info).release()
            },
            copyDescription: nil
        )
        // Set when an existing port was returned instead of a new one.
        var reusedPort: DarwinBoolean = false
        let created = CFMessagePortCreateLocal(nil, name as CFString, { _, message, data, info in
            guard let info else { return nil }
            let state = Unmanaged<ContextState>.fromOpaque(info).takeUnretainedValue()
            // Any local process may send here, so check the size before copying.
            if let data, CFDataGetLength(data) > ContextWire.requestLimit {
                return Unmanaged.passRetained(Data([ContextPortError.tooLarge.rawValue]) as CFData)
            }
            // Copy: the incoming buffer may only be valid during this callback.
            let request = data.map { [UInt8]($0 as Data) } ?? []
            return Unmanaged.passRetained(state.reply(to: message, request: request) as CFData)
        }, &context, &reusedPort)
        guard let created, !reusedPort.boolValue else { throw ContextPortError.unreachable }

        self.code = code
        self.state = state
        port = created

        let queue = DispatchQueue(label: "se.ninjasenap.Reprise.context")
        CFMessagePortSetDispatchQueue(created, queue)
        // Access checks enforce the deadline. This wipes idle content shortly afterwards.
        let seconds = Double(lifetime.components.seconds) + 1
        queue.asyncAfter(wallDeadline: .now() + seconds) { [weak state] in state?.expireIfDue() }
    }

    deinit { close() }

    package func readPrompt() throws -> String { try state.readPrompt() }

    package func submit(_ plan: String) throws { try state.submit(plan) }

    /// Wipes the content before invalidating the port, so an in-flight request is refused.
    package func close() {
        state.end()
        CFMessagePortInvalidate(port)
    }
}

/// App side. Generate a fresh secret per publication and keep it in app memory only.
///
/// Calls block for at most 0.5 seconds while sending and awaiting the reply. Do not call
/// concurrently for the same code: Core Foundation shares one remote port per name in a process.
package enum ContextPeer {
    /// After `.noReply` the prompt may have been published; revoke with the same secret.
    package static func publish(_ prompt: String, code: String, secret: UUID) throws {
        try ContextWire.validate(prompt, limit: ContextWire.promptLimit)
        _ = try send(.publish, text: prompt, code: code, secret: secret)
    }

    /// Consumes the plan. `.pending` leaves the exchange intact. A plan lost to `.noReply` cannot
    /// be taken again.
    package static func take(code: String, secret: UUID) throws -> String {
        let plan = try send(.take, text: "", code: code, secret: secret)
        try ContextWire.validate(plan, limit: ContextWire.planLimit)
        return plan
    }

    package static func revoke(code: String, secret: UUID) throws {
        _ = try send(.revoke, text: "", code: code, secret: secret)
    }

    private static func send(
        _ operation: ContextWire.Operation, text: String, code: String, secret: UUID
    ) throws -> String {
        let name = try ContextWire.portName(code)
        guard let remote = CFMessagePortCreateRemote(nil, name as CFString) else {
            throw ContextPortError.unreachable
        }
        var request = withUnsafeBytes(of: secret.uuid) { Data($0) }
        request.append(contentsOf: text.utf8)

        // A private run loop mode keeps unrelated app events from running during the wait.
        var response: Unmanaged<CFData>?
        let result = CFMessagePortSendRequest(
            remote, operation.rawValue, request as CFData,
            ContextWire.sendTimeout, ContextWire.replyTimeout,
            ContextWire.replyMode as CFString, &response
        )
        let data = response?.takeRetainedValue()
        if result == Int32(kCFMessagePortReceiveTimeout)
            || result == Int32(kCFMessagePortBecameInvalidError) {
            throw ContextPortError.noReply
        }
        guard result == Int32(kCFMessagePortSuccess) else { throw ContextPortError.unreachable }
        guard let data else { throw ContextPortError.noReply }
        guard CFDataGetLength(data) <= ContextWire.replyLimit else { throw ContextPortError.tooLarge }

        let bytes = [UInt8](data as Data)
        guard let status = bytes.first else { throw ContextPortError.refused }
        guard status == 0 else { throw ContextPortError(rawValue: status) ?? .refused }
        return try ContextWire.decode(bytes.dropFirst())
    }
}
