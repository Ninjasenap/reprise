import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct AgentBridgeTests {
    private struct Refused: Error {}

    /// Records calls in memory. No test opens a port.
    @MainActor
    private final class Peer {
        var published: [(text: String, code: String, secret: UUID)] = []
        var taken: [(code: String, secret: UUID)] = []
        var revoked: [(code: String, secret: UUID)] = []
        var plan: String?
        var refusesPublish = false
        var refusesRevoke = false

        var transport: AgentBridge.Transport {
            .init(
                publish: { text, code, secret in
                    self.published.append((text, code, secret))
                    if self.refusesPublish { throw Refused() }
                },
                take: { code, secret in
                    self.taken.append((code, secret))
                    guard let plan = self.plan else { throw Refused() }
                    return plan
                },
                revoke: { code, secret in
                    self.revoked.append((code, secret))
                    if self.refusesRevoke { throw Refused() }
                })
        }
    }

    private final class Handle {}

    private let first = "0123456789abcdef"
    private let second = "fedcba9876543210"
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let binding = AgentBridge.Binding(token: UUID(), revision: 7, visit: UUID())

    private func open(_ bridge: AgentBridge, code: String) throws {
        try bridge.open("Synthetic handoff", code: code, binding: binding, issued: now,
                        expires: now.addingTimeInterval(AgentHandoff.lifetime))
    }

    @Test func acceptsOnlyTheExactCodeFormat() {
        #expect(AgentBridge.code(" \(first)\n") == first)
        for raw in ["", "0123456789abcde", "0123456789abcdef0", "0123456789ABCDEF",
                    "0123456789abcdeg", "01234567 9abcdef", "０123456789abcdef"] {
            #expect(AgentBridge.code(raw) == nil, "\(raw)")
        }
    }

    @Test func invalidCodeSharesNothingAndKeepsTheCurrentExchange() throws {
        let peer = Peer(), bridge = AgentBridge(transport: peer.transport)
        try open(bridge, code: first)
        #expect(throws: AgentBridge.Problem.code) { try open(bridge, code: "synthetic") }
        #expect(peer.published.count == 1)
        #expect(peer.revoked.isEmpty)
        #expect(bridge.active)
    }

    @Test func publishesTheExactTextWithAFreshSecretAndRevokesTheOldOne() throws {
        let peer = Peer(), bridge = AgentBridge(transport: peer.transport)
        try open(bridge, code: first)
        try open(bridge, code: second)
        #expect(peer.published.map(\.text) == ["Synthetic handoff", "Synthetic handoff"])
        #expect(peer.published.map(\.code) == [first, second])
        #expect(peer.published[0].secret != peer.published[1].secret)
        #expect(peer.revoked.map(\.code) == [first])
        #expect(peer.revoked.first?.secret == peer.published[0].secret)
    }

    @Test func failedPublicationIsWithdrawnAndLeavesNothingActive() {
        let peer = Peer(), bridge = AgentBridge(transport: peer.transport)
        peer.refusesPublish = true
        #expect(throws: AgentBridge.Problem.unreachable) { try open(bridge, code: first) }
        #expect(!bridge.active)
        #expect(peer.revoked.map(\.secret) == peer.published.map(\.secret))
        #expect(throws: AgentBridge.Problem.stale) { _ = try bridge.proposal() }
        #expect(peer.taken.isEmpty)
    }

    @Test func waitsForThePairedExchangeAndKeepsItsPlanAfterACancelledReview() throws {
        let peer = Peer(), bridge = AgentBridge(transport: peer.transport)
        try open(bridge, code: first)
        #expect(throws: AgentBridge.Problem.waiting) { _ = try bridge.proposal() }
        #expect(bridge.active)
        peer.plan = "Synthetic plan"
        #expect(try bridge.proposal() == "Synthetic plan")
        peer.plan = "Another plan"
        #expect(try bridge.proposal() == "Synthetic plan")
        #expect(peer.taken.count == 2)
        #expect(peer.taken.allSatisfy { $0.code == first && $0.secret == peer.published[0].secret })
    }

    @Test func revocationDropsAReceivedPlanEvenWithoutConfirmation() throws {
        let peer = Peer(), bridge = AgentBridge(transport: peer.transport)
        try open(bridge, code: first)
        peer.plan = "Synthetic plan"
        _ = try bridge.proposal()
        peer.refusesRevoke = true
        #expect(!bridge.close())
        #expect(!bridge.active)
        #expect(throws: AgentBridge.Problem.stale) { _ = try bridge.proposal() }
        #expect(bridge.close())
        #expect(peer.revoked.count == 1)
    }

    @Test func matchesOnlyTheSharedStateWithinItsLifetime() throws {
        let peer = Peer(), bridge = AgentBridge(transport: peer.transport)
        #expect(!bridge.matches(binding, now: now))
        try open(bridge, code: first)
        #expect(bridge.matches(binding, now: now))
        #expect(!bridge.matches(nil, now: now))
        #expect(!bridge.matches(AgentBridge.Binding(token: UUID(), revision: 7, visit: binding.visit), now: now))
        #expect(!bridge.matches(AgentBridge.Binding(token: binding.token, revision: 8, visit: binding.visit), now: now))
        #expect(!bridge.matches(AgentBridge.Binding(token: binding.token, revision: 7, visit: UUID()), now: now))
        #expect(!bridge.matches(binding, now: now.addingTimeInterval(-1)))
        #expect(!bridge.matches(binding, now: now.addingTimeInterval(AgentHandoff.lifetime)))
    }

    @Test func withdrawingEndsTheHandoffButKeepsSelectedWindows() throws {
        let session = AgentSession<Handle>()
        try session.capture(Handle(), label: "Rapport") { $0 === $1 }
        let handoff = try session.prepare(
            workspaces: [.init(id: UUID(), name: "Synthetic A", template: .preset(.focus))], now: now)
        let display = ConfigurationDisplay(
            id: UUID(), name: "Synthetic Screen", frame: CGRect(x: 0, y: 0, width: 1600, height: 900),
            area: CGRect(x: 0, y: 0, width: 1600, height: 875), generation: 1)
        session.activate(handoff, revision: 7, visit: UUID(), display: display)
        #expect(session.token == handoff.token)
        session.withdraw()
        #expect(session.token == nil)
        #expect(!session.hasHandoff)
        #expect(session.captures.map(\.label) == ["Rapport"])
    }

    @Test func disclosureWarnsAboutTheClientInsteadOfTheClipboard() {
        let text = AgentScope.disclosure(names: ["Synthetic A"], total: 2, labels: ["Rapport"],
                                         display: "Synthetic Screen", notice: AgentBridge.notice)
        #expect(text.contains("Synthetic A"))
        #expect(text.contains("Rapport"))
        #expect(text.contains("litar på"))
        #expect(text.contains("kan läsa och spara"))
        #expect(!text.contains("Urklippshistorik"))
    }
}
