import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// Every window and file is synthetic: the callbacks are stubs, nothing is opened and no Word file is created.
@MainActor
struct LinkedWordCaptureTests {
    enum Step: CaseIterable { case consent, inspect, approve, confirm, validate }
    enum Change: CaseIterable { case scope, catalogue, taskCancelled }

    @MainActor private final class Probe {
        var calls: [Step] = []
        var reviewed: [[URL?]] = []
        var isCurrent = true
        var declined: Step?
        var after: (Step) -> Void = { _ in }
        var outcome: LinkedWordCapture.Outcome?

        func record(_ step: Step) -> Bool {
            calls.append(step)
            after(step)
            return step != declined
        }
    }

    private struct Fixture {
        let dir: URL, desktop: Desktop, neighbour: UUID, old: URL, new: URL, alias: URL
    }

    private let generation: UInt64 = 7

    private func withFixture(_ body: @MainActor (Fixture) async throws -> Void) async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("reprise-word-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let desktop = try Desktop(directory: dir)
        let neighbour = try #require(desktop.book.projects.first { $0.id != desktop.book.active })
        func file(_ name: String) -> URL { dir.appendingPathComponent(name, isDirectory: false) }
        let fixture = Fixture(dir: dir, desktop: desktop, neighbour: neighbour.id,
                              old: file("Old.docx"), new: file("New.docx"), alias: file("NEW.docx"))
        let layout = try ZoneTemplate(name: "Fokus", widths: [50, 50], rows: 1)
        try desktop.configure(desktop.active.id) { $0.custom = layout }
        try saveDocument(fixture.old, for: desktop.active.id, in: desktop)
        try await body(fixture)
        for url in [fixture.old, fixture.new] {
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    private func saveDocument(_ file: URL, for id: UUID, in desktop: Desktop) throws {
        let tab = "https://example.invalid/reference"
        let chat = "https://chatgpt.com/c/" + UUID().uuidString
        var options = try #require(desktop.book.projects.first { $0.id == id }).options
        options.resources = try ProjectResources(tabs: [tab], chat: chat, document: file)
        try desktop.edit { try $0.setOptions(options, for: id) }
    }

    /// Runs in its own task so that a cancellation never reaches the test itself.
    private func capture(_ fixture: Fixture, file: URL, probe: Probe) async throws -> LinkedWordCapture.Outcome? {
        try await Task { @MainActor in
            probe.outcome = try await LinkedWordCapture.run(
                desktop: fixture.desktop, generation: generation,
                current: { probe.isCurrent },
                consent: { probe.record(.consent) },
                inspect: { _ = probe.record(.inspect); return (file: file, review: "synthetic") },
                approve: { old, new in probe.reviewed.append([old, new]); return probe.record(.approve) },
                confirm: { review in #expect(review == "synthetic"); return probe.record(.confirm) },
                validateFile: { review in
                    #expect(review == "synthetic")
                    guard probe.record(.validate) else { throw Desktop.Problem.changed }
                })
        }.value
        return probe.outcome
    }

    private func apply(_ change: Change, to fixture: Fixture, probe: Probe) {
        switch change {
        case .scope: probe.isCurrent = false
        case .taskCancelled: withUnsafeCurrentTask { $0?.cancel() }
        case .catalogue:
            do {
                let second = try Desktop(directory: fixture.dir)
                try second.configure(second.active.id) { $0.previewDelay = 600 }
            } catch { Issue.record(error) }
        }
    }

    @Test func savedDocumentReloadsAndPreservesEverythingElse() async throws {
        try await withFixture { fixture in
            let before = fixture.desktop.book, probe = Probe()
            var expected = fixture.desktop.active.options
            expected.resources = try ProjectResources(
                tabs: expected.resources.tabs, chat: expected.resources.chat, document: fixture.new)
            let result = try await capture(fixture, file: fixture.new, probe: probe)
            #expect(result == .saved)
            #expect(probe.calls == Step.allCases && probe.reviewed == [[fixture.old, fixture.new]])
            let reloaded = try Desktop(directory: fixture.dir)
            #expect(reloaded.active.options == expected && reloaded.book.active == before.active)
            let rest = before.projects.filter { $0.id != before.active }
            #expect(reloaded.book.projects.filter { $0.id != before.active } == rest)
            let prompt = try ConfigurationReview.activePrompt(reloaded.book, revision: reloaded.revision)
            #expect(!prompt.contains("New.docx") && !prompt.contains("example.invalid"))
        }
    }

    @Test(arguments: [Step.consent, .approve])
    func decliningStopsWithoutSaving(at step: Step) async throws {
        try await withFixture { fixture in
            let before = fixture.desktop.book, probe = Probe()
            probe.declined = step
            let result = try await capture(fixture, file: fixture.new, probe: probe)
            #expect(result == .cancelled)
            #expect(probe.calls == Array(Step.allCases.prefix { $0 != step }) + [step])
            let after = try Desktop(directory: fixture.dir).book
            #expect(after == before)
        }
    }

    @Test(arguments: Step.allCases, Change.allCases)
    func changedStateStopsAfterCallback(step: Step, change: Change) async throws {
        try await withFixture { fixture in
            let before = fixture.desktop.book, probe = Probe()
            probe.after = { [weak probe] in
                if $0 == step, let probe { apply(change, to: fixture, probe: probe) }
            }
            let outcome = try? await capture(fixture, file: fixture.new, probe: probe)
            #expect(outcome == nil)
            #expect(probe.calls == Array(Step.allCases.prefix { $0 != step }) + [step])
            let reloaded = try Desktop(directory: fixture.dir)
            #expect(reloaded.active.options.resources.document == fixture.old)
            if change == .catalogue { #expect(reloaded.active.options.previewDelay == 600) }
            else { #expect(reloaded.book == before) }
        }
    }

    @Test func documentOwnedElsewhereReturnsVisitWithoutApproval() async throws {
        try await withFixture { fixture in
            let desktop = fixture.desktop, probe = Probe()
            try saveDocument(fixture.new, for: fixture.neighbour, in: desktop)
            let before = desktop.book
            let plan = try #require(DocumentVisit(file: fixture.new, book: before, revision: desktop.revision,
                                                  visit: desktop.visit, display: generation))
            let result = try await capture(fixture, file: fixture.new, probe: probe)
            #expect(result == .visit(plan))
            #expect(plan.destination == fixture.neighbour && probe.calls == [.consent, .inspect])
            let after = try Desktop(directory: fixture.dir).book
            #expect(after == before)
        }
    }

    @Test(arguments: [true, false])
    func spellingAliasIsRefusedBeforeApproval(ownedByActive: Bool) async throws {
        try await withFixture { fixture in
            let desktop = fixture.desktop, probe = Probe()
            try saveDocument(fixture.alias, for: ownedByActive ? desktop.active.id : fixture.neighbour, in: desktop)
            let before = desktop.book
            let outcome = try? await capture(fixture, file: fixture.new, probe: probe)
            #expect(outcome == nil)
            #expect(probe.calls == [.consent, .inspect])
            let after = try Desktop(directory: fixture.dir).book
            #expect(after == before)
        }
    }

    @Test(arguments: [Step.confirm, .validate])
    func refusedProofLeavesThePreviousReferenceAlone(step: Step) async throws {
        try await withFixture { fixture in
            let before = fixture.desktop.book, probe = Probe()
            probe.declined = step
            let outcome = try? await capture(fixture, file: fixture.new, probe: probe)
            #expect(outcome == nil)
            #expect(probe.calls == Array(Step.allCases.prefix { $0 != step }) + [step])
            let after = try Desktop(directory: fixture.dir).book
            #expect(after == before)
        }
    }

    @Test func alreadySavedStopsAfterInspection() async throws {
        try await withFixture { fixture in
            let before = fixture.desktop.revision, probe = Probe()
            let outcome = try await capture(fixture, file: fixture.old, probe: probe)
            #expect(outcome == .unchanged)
            #expect(probe.calls == [.consent, .inspect])
            let after = try Desktop(directory: fixture.dir).revision
            #expect(after == before)
        }
    }

    @Test(arguments: [Step.consent, .approve])
    func staleDialogNeverCountsAsAUserDecline(step: Step) async throws {
        try await withFixture { fixture in
            let revision = fixture.desktop.revision
            let probe = Probe()
            do {
                _ = try await LinkedWordCapture.run(
                    desktop: fixture.desktop, generation: generation, current: { true },
                    consent: {
                        if step == .consent { throw Desktop.Problem.changed }
                        return true
                    }, inspect: {
                        _ = probe.record(.inspect)
                        return (fixture.new, true)
                    }, approve: { _, _ in throw Desktop.Problem.changed },
                    confirm: { _ in probe.record(.confirm) }, validateFile: { _ in _ = probe.record(.validate) })
                Issue.record("A stale dialog must stop the operation")
            } catch Desktop.Problem.changed {}
            #expect(probe.calls == (step == .consent ? [] : [.inspect]))
            let after = try Desktop(directory: fixture.dir)
            #expect(after.revision == revision)
        }
    }
}
