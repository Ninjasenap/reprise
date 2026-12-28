import Foundation
import RepriseCore
import Testing
@testable import RepriseMac

@MainActor
@Suite("Browser preview")
struct BrowserPreviewTests {
    struct Rejected: Error {}

    /// Synthetic session state driving the same gate and reservation as `open`.
    @MainActor
    final class Probe {
        let owner = UUID()
        let project = UUID()
        var session: BrowserDelivery?
        var terminated = false
        var diesAfterSample = false
        var events: [String] = []

        init(_ session: BrowserDelivery? = nil) { self.session = session }

        func preview(busy: Bool = false) -> ProjectBrowser.Preview {
            ProjectBrowser.Preview(
                owner: owner, project: project, delivery: session,
                terminated: terminated, busy: busy
            )
        }

        func reserve(_ expected: ProjectBrowser.Preview?) async throws -> BrowserDelivery {
            try await ProjectBrowser.reserve(
                stillCurrent: { true },
                cached: { () throws -> BrowserDelivery? in
                    let known = self.session
                    let current = self.preview()
                    if self.diesAfterSample { self.terminated = true }
                    return try current.cached(known, for: expected)
                },
                verify: { self.events.append("verify") },
                prepare: { () throws -> Int in
                    self.events.append("prepare")
                    return 1
                },
                handoff: { (_: Int) async throws -> BrowserDelivery in
                    self.events.append("launch")
                    return BrowserPreviewTests.delivery()
                },
                retain: { reserved in
                    self.events.append("retain")
                    self.session = reserved
                    self.terminated = false
                }
            )
        }
    }

    static func delivery(fails: Bool = false) -> BrowserDelivery {
        BrowserDelivery(transport: .init(
            permitted: { _ in true },
            send: { _, _ in if fails { throw Rejected() } }
        ))
    }

    static func send(_ delivery: BrowserDelivery) async throws {
        let resources = try ProjectResources(tabs: ["https://example.test/"], chat: nil, document: nil)
        _ = try await delivery.deliver(resources, to: 4242, check: {})
    }

    private func expectStale(_ probe: Probe, _ preview: ProjectBrowser.Preview) async {
        await #expect(throws: ProjectBrowser.Failure.changed) {
            _ = try await probe.reserve(preview)
        }
        #expect(probe.events.isEmpty)
    }

    @Test("Modes follow the session state")
    func modes() async throws {
        #expect(Probe().preview().mode == .launch)
        #expect(Probe().preview(busy: true).mode == .uncertain)
        #expect(Probe(.recovered()).preview().mode == .recovered)

        let probe = Probe(Self.delivery())
        #expect(probe.preview().mode == .send)
        try await Self.send(try #require(probe.session))
        #expect(probe.preview().mode == .reuse)
        probe.terminated = true
        #expect(probe.preview().mode == .launch)

        let failing = Self.delivery(fails: true)
        await #expect(throws: BrowserDelivery.Failure.uncertain) {
            try await Self.send(failing)
        }
        let blocked = Probe(failing)
        let uncertain = blocked.preview()
        #expect(uncertain.mode == .uncertain)
        #expect(throws: ProjectBrowser.Failure.uncertain) {
            try uncertain.requireMatch(blocked.preview())
        }
    }

    @Test("An active delivery is uncertain")
    func active() async throws {
        let probe = Probe(Self.delivery())
        let session = try #require(probe.session)
        let resources = try ProjectResources(tabs: ["https://example.test/"], chat: nil, document: nil)
        _ = try await session.deliver(resources, to: 4242, check: {
            #expect(probe.preview().mode == .uncertain)
        })
    }

    @Test("Window liveness is checked after consent even if the Edge process survived")
    func survivingProcess() async throws {
        try Probe().preview().checkWindow {
            Issue.record("A new launch has no window to inspect")
            return nil
        }
        let pending = Self.delivery()
        try Probe(pending).preview().checkWindow { nil }
        #expect(throws: ProjectBrowser.Failure.window) {
            try Probe(pending).preview().checkWindow { false }
        }
        try await Self.send(pending)
        for delivery in [pending, .recovered()] {
            let preview = Probe(delivery).preview()
            try preview.checkWindow { true }
            #expect(throws: ProjectBrowser.Failure.window) { try preview.checkWindow { false } }
            #expect(throws: ProjectBrowser.Failure.window) { try preview.checkWindow { nil } }
        }
    }

    @Test("Previewing and matching never touch the transport")
    func noEffects() throws {
        let probe = Probe(BrowserDelivery(transport: .init(
            permitted: { _ in
                Issue.record("Unexpected permission check")
                return false
            },
            send: { _, _ in Issue.record("Unexpected send") }
        )))
        try probe.preview().requireMatch(probe.preview())
        #expect(probe.preview().mode == .send)
        #expect(probe.events.isEmpty)
    }

    @Test("A session that died or vanished cannot become a launch")
    func neverLaunchesInstead() async {
        let dead = Probe(Self.delivery())
        let deadPreview = dead.preview()
        dead.terminated = true
        await expectStale(dead, deadPreview)

        let gone = Probe(.recovered())
        let gonePreview = gone.preview()
        gone.session = nil
        await expectStale(gone, gonePreview)
    }

    @Test("A launch preview rejects any replacement session", arguments: [false, true])
    func launchReplacement(terminated: Bool) async {
        let probe = Probe()
        let preview = probe.preview()
        probe.session = Self.delivery()
        probe.terminated = terminated
        await expectStale(probe, preview)
    }

    @Test("Reuse cannot become delivery, and sessions cannot be swapped")
    func sessionChanges() async throws {
        let reused = Probe(Self.delivery())
        try await Self.send(try #require(reused.session))
        let reuse = reused.preview()
        reused.session = Self.delivery()
        await expectStale(reused, reuse)

        let swapped = Probe(Self.delivery())
        let first = swapped.preview()
        swapped.session = Self.delivery()
        await expectStale(swapped, first)

        let sent = Probe(Self.delivery())
        let send = sent.preview()
        try await Self.send(try #require(sent.session))
        await expectStale(sent, send)
    }

    @Test("A matching reuse or recovery never sends links", arguments: [false, true])
    func reuseWithoutDelivery(recovered: Bool) async throws {
        let session = recovered ? BrowserDelivery.recovered() : Self.delivery()
        if !recovered { try await Self.send(session) }
        let probe = Probe(session)
        let preview = probe.preview()
        #expect(preview.mode == (recovered ? .recovered : .reuse))
        let same = try await probe.reserve(preview)
        #expect(same === session && probe.events.isEmpty)
        let resources = try ProjectResources(tabs: ["https://example.test/another"], chat: nil, document: nil)
        let sent = try await same.deliver(resources, to: 4242) {
            Issue.record("Unexpected delivery check")
        }
        #expect(!sent)
    }

    @Test("A preview is bound to its browser and project")
    func binding() throws {
        let browser = ProjectBrowser()
        let project = UUID()
        let preview = browser.preview(project: project)
        #expect(preview.mode == .launch)
        try browser.validate(preview, project: project)
        #expect(throws: ProjectBrowser.Failure.changed) {
            try browser.validate(preview, project: UUID())
        }
        #expect(throws: ProjectBrowser.Failure.changed) {
            try ProjectBrowser().validate(preview, project: project)
        }
    }

    @Test("An uncertain preview is always rejected")
    func uncertain() async {
        let probe = Probe(Self.delivery())
        let preview = probe.preview(busy: true)
        await #expect(throws: ProjectBrowser.Failure.uncertain) {
            _ = try await probe.reserve(preview)
        }
        #expect(probe.events.isEmpty)
    }

    @Test("Death after the sample returns the cached session without launching")
    func deathAfterSample() async throws {
        let probe = Probe(Self.delivery())
        probe.diesAfterSample = true
        let reserved = try await probe.reserve(probe.preview())
        #expect(reserved === probe.session)
        #expect(probe.terminated)
        #expect(probe.events.isEmpty)
    }

    @Test("A matching launch preview launches once", arguments: [false, true])
    func matchingLaunch(previouslyTerminated: Bool) async throws {
        let probe = Probe(previouslyTerminated ? Self.delivery() : nil)
        probe.terminated = previouslyTerminated
        let preview = probe.preview()
        _ = try await probe.reserve(preview)
        #expect(probe.events == ["verify", "prepare", "launch", "retain"])

        probe.events = []
        await expectStale(probe, preview)
    }

    @Test("Manual open still reuses a live session and replaces a dead one")
    func manual() async throws {
        let probe = Probe(Self.delivery())
        let original = probe.session
        #expect(try await probe.reserve(nil) === original)
        #expect(probe.events.isEmpty)

        probe.terminated = true
        #expect(try await probe.reserve(nil) !== original)
        #expect(probe.events == ["verify", "prepare", "launch", "retain"])
    }
}
