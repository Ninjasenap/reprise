import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct ContextPromptBridgeTests {
    /// Fails in memory with the given errors. No test opens a port.
    @MainActor
    private final class Peer {
        var takeError: ContextPortError?
        var revokeError: ContextPortError?
        var takes = 0
        var revokes = 0

        var transport: AgentBridge.Transport {
            .init(
                publish: { _, _, _ in },
                take: { _, _ in
                    self.takes += 1
                    if let error = self.takeError { throw error }
                    return "Synthetic plan"
                },
                revoke: { _, _ in
                    self.revokes += 1
                    if let error = self.revokeError { throw error }
                })
        }
    }

    private func opened(_ peer: Peer) throws -> AgentBridge {
        let bridge = AgentBridge(transport: peer.transport)
        let now = Date(timeIntervalSince1970: 1_000_000)
        try bridge.open("Synthetic handoff", code: "0123456789abcdef",
                        binding: .init(token: UUID(), revision: 7, visit: UUID()),
                        issued: now, expires: now.addingTimeInterval(AgentHandoff.lifetime))
        return bridge
    }

    @Test func undeliveredOrPendingRequestsCanBeRetried() throws {
        for error in [ContextPortError.pending, .unreachable] {
            let peer = Peer()
            let bridge = try opened(peer)
            peer.takeError = error
            #expect(throws: AgentBridge.Problem.waiting) { _ = try bridge.proposal() }
            #expect(bridge.active)
            #expect(peer.revokes == 0)
            peer.takeError = nil
            #expect(try bridge.proposal() == "Synthetic plan")
        }
    }

    @Test func permanentFailuresEndTheExchange() throws {
        let cases: [(ContextPortError, AgentBridge.Problem)] = [
            (.ended, .stale), (.refused, .stale), (.notPublished, .stale),
            (.noReply, .lost), (.tooLarge, .invalid), (.invalidText, .invalid)
        ]
        for (error, problem) in cases {
            let peer = Peer()
            let bridge = try opened(peer)
            peer.takeError = error
            #expect(throws: problem) { _ = try bridge.proposal() }
            #expect(!bridge.active)
            #expect(peer.revokes == 1)
            // A later attempt never reaches the peer.
            #expect(throws: AgentBridge.Problem.stale) { _ = try bridge.proposal() }
            #expect(peer.takes == 1)
        }
    }

    @Test func closingAfterAFetchedPlanCountsAsConfirmed() throws {
        let peer = Peer()
        let bridge = try opened(peer)
        _ = try bridge.proposal()
        peer.revokeError = .ended
        #expect(bridge.close())
        #expect(!bridge.active)
    }

    @Test func permanentFailuresExplainHowToStartOver() {
        for problem in [AgentBridge.Problem.stale, .lost] {
            #expect(problem.localizedDescription.contains("reprise_pair"))
            #expect(problem.localizedDescription.contains("nytt underlag"))
        }
    }
}
