import Foundation
import RepriseCore

/// At most one handoff shared with a local MCP client that the user paired by code.
/// Memory only, and free of desktop access. A received plan is untrusted text and never
/// grants authority: `AgentSession` still validates it and the user still approves it.
@MainActor
final class AgentBridge {
    enum Problem: String, LocalizedError {
        case code = "Ange de 16 tecknen från verktyget reprise_pair. Koden innehåller bara siffror och bokstäverna a till f."
        case unreachable = "Underlaget kunde inte delas. Kontrollera att MCP-klienten körs och att koden är aktuell. Hämta annars en ny kod med reprise_pair."
        case waiting = "Inget förslag kunde hämtas. Inget har ändrats. Vänta tills din AI har lämnat ett förslag och försök igen. Om MCP-klienten har avslutats behöver du dela ett nytt underlag."
        case invalid = "Förslaget har fel format eller innehåller otillåtna val. Inget har ändrats och delningen är avslutad. Dela ett nytt underlag med en ny kod."
        case stale = "Delningen gäller inte längre. Den kan ha gått ut, avslutats av MCP-klienten eller blivit inaktuell när något ändrades i Reprise. Inget har ändrats av förslaget. Be din AI om en ny kod med reprise_pair och dela ett nytt underlag."
        case lost = "Svaret från MCP-klienten gick förlorat och kan inte hämtas igen. Inget har ändrats och delningen är avslutad. Be din AI om en ny kod med reprise_pair och dela ett nytt underlag."

        var errorDescription: String? { rawValue }
    }

    /// The local peer, replaceable so that tests never open a port.
    @MainActor
    struct Transport {
        let publish: @MainActor (_ text: String, _ code: String, _ secret: UUID) throws -> Void
        let take: @MainActor (_ code: String, _ secret: UUID) throws -> String
        let revoke: @MainActor (_ code: String, _ secret: UUID) throws -> Void

        static let local = Transport(
            publish: { try ContextPeer.publish($0, code: $1, secret: $2) },
            take: { try ContextPeer.take(code: $0, secret: $1) },
            revoke: { try ContextPeer.revoke(code: $0, secret: $1) })
    }

    /// The exact handoff and desktop state that were shared.
    struct Binding: Equatable {
        let token: UUID
        let revision: Int64
        let visit: UUID
    }

    private struct Lease {
        let code: String
        let secret: UUID
        let binding: Binding
        let issued: Date
        let expires: Date
        /// Kept so that a cancelled review can be reopened without a second exchange.
        var plan: String?
    }

    static let notice = "Underlaget gäller en gång i 15 minuter och skickas direkt till den lokala MCP-klienten, inte via urklipp. Klienten och dess AI-tjänst kan läsa och spara texten. Dela den bara om koden kommer från en klient som du litar på. Text som redan har lästs kan inte återkallas."

    private let transport: Transport
    private var lease: Lease?
    var active: Bool { lease != nil }

    init(transport: Transport = .local) { self.transport = transport }

    /// Accepts surrounding whitespace from typing, but no other variation.
    static func code(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count == 16,
              text.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return text
    }

    /// Replaces any earlier exchange. A failed publication leaves nothing active.
    func open(_ text: String, code raw: String, binding: Binding, issued: Date, expires: Date) throws {
        guard let code = Self.code(raw) else { throw Problem.code }
        close()
        let secret = UUID()
        do { try transport.publish(text, code, secret) }
        catch {
            // The peer may have accepted the text even if its answer was lost.
            try? transport.revoke(code, secret)
            throw Problem.unreachable
        }
        lease = Lease(code: code, secret: secret, binding: binding, issued: issued, expires: expires)
    }

    func matches(_ binding: Binding?, now: Date) -> Bool {
        guard let lease else { return false }
        return lease.binding == binding && now >= lease.issued && now < lease.expires
    }

    /// Reads only from the paired exchange. `waiting` keeps it available for another attempt.
    /// Any other failure is permanent and has already ended the exchange.
    func proposal() throws -> String {
        guard let lease else { throw Problem.stale }
        if let plan = lease.plan { return plan }
        let plan: String
        do { plan = try transport.take(lease.code, lease.secret) }
        catch {
            let problem = Self.problem(taking: error)
            // After a lost reply the peer may still hold the text, so closing also revokes it.
            if problem != .waiting { close() }
            throw problem
        }
        self.lease?.plan = plan
        return plan
    }

    private static func problem(taking error: any Error) -> Problem {
        guard let error = error as? ContextPortError else { return .waiting }
        switch error {
        // An unreachable peer never received the request, so nothing was consumed.
        case .pending, .unreachable: return .waiting
        case .noReply: return .lost
        case .invalidText, .tooLarge: return .invalid
        case .ended, .refused, .notPublished, .invalidCode, .alreadyPublished, .alreadySubmitted: return .stale
        }
    }

    /// Always ends the local exchange. Returns false if the peer did not confirm.
    @discardableResult
    func close() -> Bool {
        guard let old = lease else { return true }
        lease = nil
        do { try transport.revoke(old.code, old.secret) }
        catch ContextPortError.ended { return true } // A successful take already consumed the pairing.
        catch { return false }
        return true
    }
}
