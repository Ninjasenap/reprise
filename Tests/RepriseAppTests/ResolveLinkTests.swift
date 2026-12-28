import AppKit
import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

/// Synthetic state only. No window, process or dialog is touched.
@MainActor
struct ResolveLinkTests {
    @MainActor
    private final class Probe {
        var events: [String] = []
        var current = true
        var focused = true
        var approves = true
        /// Runs after each signature check, numbered from one.
        var afterVerify: (Int) throws -> Void = { _ in }
        var afterConsent: () -> Void = {}
        var onPause: () -> Void = {}
        private var checks = 0

        func run() async throws -> Bool {
            try await ResolveLink.run(
                current: { self.current }, focused: { self.focused },
                verify: {
                    self.checks += 1
                    self.events.append("verify")
                    try self.afterVerify(self.checks)
                },
                consent: {
                    self.events.append("consent")
                    self.afterConsent()
                    return self.approves
                },
                pause: {
                    self.events.append("pause")
                    self.onPause()
                },
                commit: { self.events.append("commit") }
            )
        }
    }

    private struct BadSignature: Error {}

    private func rule(_ id: String = "test.synthetic.one", in workspace: UUID, shares: Set<UUID> = []) throws -> DurableLink {
        let app = try #require(ResumeApp(workspace: workspace, bundleID: id, team: "ABCDE12345",
                                         requirement: "identifier \"\(id)\" and anchor apple generic"))
        return try #require(DurableLink(app: app, shares: shares, zones: [:]))
    }

    // MARK: Rule

    @Test func onlyARuleThatIncludesTheWorkspaceResolvesForTheExactApp() throws {
        let a = UUID(), b = UUID(), c = UUID()
        let own = try rule(in: a, shares: [b]), other = try rule("test.synthetic.two", in: b)
        let rules = [own, other]
        #expect(ResolveLink.rule(for: "test.synthetic.one", in: rules, active: a, known: [a, b]) == own)
        // A share resolves the same rule, which still names its owner.
        #expect(ResolveLink.rule(for: "test.synthetic.one", in: rules, active: b, known: [a, b]) == own)
        #expect(ResolveLink.rule(for: "test.synthetic.one", in: rules, active: c, known: [a, b, c]) == nil)
        #expect(ResolveLink.rule(for: "test.synthetic.two", in: rules, active: a, known: [a, b]) == nil)
        #expect(ResolveLink.rule(for: "test.synthetic.absent", in: rules, active: a, known: [a, b]) == nil)
        #expect(ResolveLink.rule(for: "test.synthetic.one", in: rules, active: a, known: [b]) == nil)
    }

    @Test func competingOwnersDoNotResolve() throws {
        let a = UUID(), b = UUID()
        let rules = [try rule(in: a), try rule(in: b)]
        #expect(ResolveLink.rule(for: "test.synthetic.one", in: rules, active: a, known: [a, b]) == nil)
    }

    // MARK: Order

    @Test func theProcessIsVerifiedOnBothSidesOfTheConsent() async throws {
        let probe = Probe()
        #expect(try await probe.run())
        #expect(probe.events == ["verify", "consent", "verify", "commit"])
    }

    @Test func cancellingLinksNothing() async throws {
        let probe = Probe()
        probe.approves = false
        #expect(try await !probe.run())
        #expect(probe.events == ["verify", "consent"])
    }

    @Test func aWindowWithoutFocusIsRefusedBeforeAnyCheck() async {
        let probe = Probe()
        probe.focused = false
        await #expect(throws: ResolveLinkFailure.focus) { _ = try await probe.run() }
        #expect(probe.events.isEmpty)
    }

    @Test func focusMayReturnShortlyAfterTheDialog() async throws {
        let probe = Probe()
        probe.afterConsent = { probe.focused = false }
        probe.onPause = { probe.focused = true }
        #expect(try await probe.run())
        #expect(probe.events == ["verify", "consent", "pause", "verify", "commit"])
    }

    @Test func anotherWindowAfterTheDialogStopsTheLink() async {
        let probe = Probe()
        probe.afterConsent = { probe.focused = false }
        await #expect(throws: ResolveLinkFailure.focus) { _ = try await probe.run() }
        #expect(probe.events.filter { $0 == "pause" }.count == ResolveLink.attempts)
        #expect(!probe.events.contains("commit"))
    }

    @Test(arguments: [1, 2]) func aFailedSignatureStopsTheLink(at check: Int) async {
        let probe = Probe()
        probe.afterVerify = { if $0 == check { throw BadSignature() } }
        await #expect(throws: BadSignature.self) { _ = try await probe.run() }
        #expect(probe.events.contains("consent") == (check == 2))
        #expect(!probe.events.contains("commit"))
    }

    @Test(arguments: [1, 2]) func aChangeDuringTheSignatureCheckStopsTheLink(at check: Int) async {
        let probe = Probe()
        probe.afterVerify = { if $0 == check { probe.current = false } }
        await #expect(throws: Desktop.Problem.changed) { _ = try await probe.run() }
        #expect(!probe.events.contains("commit"))
    }

    // MARK: Hint

    @Test func ambiguityPointsToTheAction() {
        let text = AppDelegate.restoreSummary(.init(ambiguous: ["test.synthetic.one"]))
        #expect(text?.contains("Flera fönster är öppna i test.synthetic.one.") == true)
        #expect(text?.contains("Koppla valt fönster") == true)
        #expect(AppDelegate.restoreLimits.contains("Koppla valt fönster"))
    }

    @Test func onlyRealAmbiguityCountsAsSeveralWindows() {
        let slow = RestorePace()
        for _ in 0..<RestorePace.patience {
            _ = slow.check(SoleWindow<Int>.waiting, launching: false, concealed: { false })
        }
        #expect(!slow.several)
        let crowded = RestorePace()
        _ = crowded.check(SoleWindow<Int>.ambiguous, launching: false, concealed: { false })
        #expect(crowded.several)
    }

    @Test func theHintIsGivenOncePerRuleAndProcess() throws {
        // The store is never read or written here.
        let service = RestoreService(store: DurableStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)))
        let a = UUID()
        let first = try rule(in: a), second = try rule("test.synthetic.two", in: a)
        #expect(service.shouldHint(first, .current))
        #expect(!service.shouldHint(first, .current))
        #expect(service.shouldHint(second, .current))
        #expect(!service.isSettled(first, .current))
    }

    @Test func theConsentStatesSharingAndTheRestartLimit() {
        let shared = AppDelegate.resolveMessage(app: "Test", shares: ["Atlas", "Studio"], zones: 2)
        #expect(shared.contains("Det delas med Atlas, Studio. Antal valda zoner: 2."))
        #expect(shared.contains("Regeln gäller appen, inte fönstret."))
        #expect(AppDelegate.resolveMessage(app: "Test", shares: [], zones: 0)
            .contains("Det delas inte med andra arbetsytor."))
    }
}
