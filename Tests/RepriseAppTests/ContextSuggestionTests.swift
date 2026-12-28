import AppKit
import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct ContextSuggestionTests {
    private func rule(_ id: String = "test.synthetic.one", in workspace: UUID,
                      shares: Set<UUID> = []) throws -> DurableLink {
        let app = try #require(ResumeApp(workspace: workspace, bundleID: id, team: "ABCDE12345",
                                         requirement: "identifier \"\(id)\" and anchor apple generic"))
        return try #require(DurableLink(app: app, shares: shares, zones: [:]))
    }

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "test.reprise.context." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    // MARK: Rules

    @Test func onlyAnotherKnownWorkspaceIsSuggested() throws {
        let here = UUID(), there = UUID(), id = "test.synthetic.one"
        let saved = try rule(in: there)
        #expect(ContextSuggestionRules.rule(for: id, in: [saved], active: here, known: [here, there]) == saved)
        #expect(ContextSuggestionRules.rule(for: id, in: [saved], active: there, known: [here, there]) == nil)
        #expect(ContextSuggestionRules.rule(for: id, in: [saved], active: here, known: [here]) == nil)
        #expect(ContextSuggestionRules.rule(for: "test.synthetic.two", in: [saved], active: here,
                                            known: [here, there]) == nil)
    }

    @Test func ambiguousAndSharedRulesAreIgnored() throws {
        let here = UUID(), there = UUID(), other = UUID(), id = "test.synthetic.one"
        let known: Set<UUID> = [here, there, other]
        let saved = try rule(in: there)
        let rival = try rule("test.Synthetic.One", in: other)
        #expect(ContextSuggestionRules.rule(for: id, in: [saved, rival], active: here, known: known) == nil)
        // A removed workspace's rule is still a competing claim.
        #expect(ContextSuggestionRules.rule(for: id, in: [saved, rival], active: here, known: [here, there]) == nil)
        let shared = try rule(in: there, shares: [here])
        #expect(ContextSuggestionRules.rule(for: id, in: [shared], active: here, known: known) == nil)
        let elsewhere = try rule(in: there, shares: [other])
        #expect(ContextSuggestionRules.rule(for: id, in: [elsewhere], active: here, known: known) == elsewhere)
    }

    @Test func aLiveLinkMustAgreeWithTheRule() {
        let here = UUID(), there = UUID()
        func agrees(_ owner: UUID, shares: Set<UUID> = [], pinned: Bool = false, reserved: Bool = false) -> Bool {
            ContextSuggestionRules.agrees(.init(owner: owner, shares: shares, pinned: pinned, reserved: reserved),
                                          target: there, active: here)
        }
        #expect(ContextSuggestionRules.agrees(nil, target: there, active: here))
        #expect(agrees(there))
        #expect(!agrees(here))
        #expect(!agrees(there, shares: [here]))
        #expect(!agrees(there, pinned: true))
        #expect(!agrees(there, reserved: true))
    }

    // MARK: Timing

    @Test func ownActionsSilenceTheActivationsTheyCause() {
        let start = ContinuousClock.now
        var gate = ContextSuggestionGate()
        // Mutating calls stay outside the macro, which captures its operands as constants.
        let initial = gate.accepts(own: false, now: start)
        gate.quiet(from: start)
        let during = gate.accepts(own: false, now: start + .seconds(1))
        let after = gate.accepts(own: false, now: start + ContextSuggestionGate.quiet)
        // A shorter request never ends a longer one.
        gate.quiet(from: start, for: .seconds(30))
        gate.quiet(from: start, for: .seconds(1))
        let extended = gate.accepts(own: false, now: start + .seconds(20))
        #expect(initial && !during && after && !extended)
    }

    @Test func theActivationAfterRepriseIsIgnoredOnce() {
        let now = ContinuousClock.now
        var gate = ContextSuggestionGate()
        let own = gate.accepts(own: true, now: now)
        let returning = gate.accepts(own: false, now: now)
        let next = gate.accepts(own: false, now: now)
        #expect(!own && !returning && next)
    }

    @Test func cooldownExpiresButDismissalDoesNot() throws {
        let start = ContinuousClock.now
        let first = ContextSuggestionGate.Key(try rule(in: UUID()).app)
        let second = ContextSuggestionGate.Key(try rule("test.synthetic.two", in: UUID()).app)
        var gate = ContextSuggestionGate()
        gate.hold(first, from: start, for: ContextSuggestionGate.cooldown)
        gate.hold(first, from: start, for: ContextSuggestionGate.retry)
        #expect(!gate.allows(first, now: start + .seconds(599)))
        #expect(gate.allows(second, now: start))
        #expect(gate.allows(first, now: start + ContextSuggestionGate.cooldown))
        gate.dismiss(first)
        #expect(!gate.allows(first, now: start + .seconds(86_400)))
    }

    // MARK: Service

    @Test func suggestionsAreOffUntilTurnedOn() throws {
        try withDefaults { defaults in
            let service = ContextSuggestionService(defaults: defaults)
            #expect(!service.enabled)
            service.setEnabled(true)
            #expect(ContextSuggestionService(defaults: defaults).enabled)
            service.setEnabled(false)
            #expect(!ContextSuggestionService(defaults: defaults).enabled)
        }
    }

    /// The test process only stands in for an app. It is never activated or inspected.
    @Test func dismissingAndTurningOffRemoveTheSuggestion() throws {
        try withDefaults { defaults in
            let service = ContextSuggestionService(defaults: defaults)
            service.setEnabled(true)
            let saved = try rule(in: UUID())
            let key = ContextSuggestionGate.Key(saved.app)
            let suggestion = ContextSuggestionService.Suggestion(
                rule: saved, app: .current, anchor: .init(visit: UUID(), revision: 1, manual: 0, display: 0))
            service.present(suggestion)
            #expect(service.current?.id == suggestion.id)
            #expect(!service.gate.allows(key, now: .now))
            service.dismiss(suggestion)
            #expect(service.current == nil)
            #expect(!service.gate.allows(key, now: ContinuousClock.now + .seconds(3_600)))
            service.present(suggestion)
            service.setEnabled(false)
            #expect(service.current == nil && service.gate.allows(key, now: .now))
        }
    }

    @Test func aReplacedCheckIsCancelled() async throws {
        let service = ContextSuggestionService(defaults: try #require(UserDefaults(suiteName: "test.reprise.unused")))
        let (stream, continuation) = AsyncStream<Bool>.makeStream()
        service.start {
            continuation.yield(Task.isCancelled)
            continuation.finish()
        }
        service.quiet()
        var cancelled = false
        for await value in stream { cancelled = value }
        #expect(cancelled)
    }

    // MARK: Menu

    #if DEBUG
    @Test func theMenuShowsTheSettingAndHidesAStaleSuggestion() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("reprise-context-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root.appendingPathComponent("Catalogue", isDirectory: true))
        let delegate = AppDelegate(testing: desktop)
        try withDefaults { defaults in
            let service = ContextSuggestionService(defaults: defaults)
            @MainActor func rows() throws -> [NSMenuItem] {
                let menu = NSMenu()
                delegate.addContextSuggestions(to: menu, service: service)
                return try #require(menu.items.first?.submenu).items
            }
            let title = "Föreslå arbetsyta när jag byter app"
            #expect(try rows().first { $0.title == title }?.state == .off)
            service.setEnabled(true)
            #expect(try rows().first { $0.title == title }?.state == .on)

            let target = try #require(desktop.book.projects.first { $0.id != desktop.active.id })
            let active = desktop.active.id
            // Reprise's own process is never eligible, so this suggestion is stale by construction.
            service.present(.init(rule: try rule(in: target.id), app: .current,
                                  anchor: .init(visit: UUID(), revision: 0, manual: 0, display: 0)))
            #expect(try !rows().contains { $0.title.hasPrefix("Byt till") })
            #expect(desktop.active.id == active)
        }
    }
    #endif
}
