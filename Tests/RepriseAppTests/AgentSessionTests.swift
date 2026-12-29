import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct AgentSessionTests {
    private final class Handle {}
    private struct Exported: Decodable {
        struct Item: Decodable { let id: UUID }
        let projects: [Item]
        let windows: [Item]
    }

    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let visit = UUID()
    private let project = UUID()
    private let display = ConfigurationDisplay(
        id: UUID(), name: "Synthetic Screen", frame: CGRect(x: 0, y: 0, width: 1600, height: 900),
        area: CGRect(x: 0, y: 0, width: 1600, height: 875), generation: 1)

    private func add(_ label: String, _ handle: Handle, to session: AgentSession<Handle>) throws {
        try session.capture(handle, label: label) { $0 === $1 }
    }

    /// Returns a reply that places the first captured window in the last zone.
    private func issue(_ session: AgentSession<Handle>) throws -> Data {
        let handoff = try session.prepare(
            workspaces: [.init(id: project, name: "Synthetic A", template: .preset(.focus))], now: now)
        session.activate(handoff, revision: 7, visit: visit, display: display)
        let context = try JSONDecoder().decode(Exported.self, from: handoff.context())
        return Data(#"{"version":1,"token":"\#(handoff.token)","project":"\#(context.projects[0].id)","windows":[{"id":"\#(context.windows[0].id)","zone":3}]}"#.utf8)
    }

    @Test func resolvesTheExactHandleAndNamesOmittedWindows() throws {
        let session = AgentSession<Handle>(), first = Handle(), second = Handle()
        try add("Rapport", first, to: session)
        try add("Källor", second, to: session)
        let review = try session.review(issue(session), revision: 7, visit: visit, now: now)
        #expect(review.workspace.id == project)
        #expect(review.targets.count == 1)
        #expect(review.targets.first?.capture.handle === first)
        #expect(review.targets.first?.zone == 2)
        #expect(review.omitted == ["Källor"])
    }

    @Test func consumesOnce() throws {
        let session = AgentSession<Handle>()
        try add("Rapport", Handle(), to: session)
        let data = try issue(session)
        let review = try session.review(data, revision: 7, visit: visit, now: now)
        try session.consume(review, now: now)
        #expect(session.captures.isEmpty)
        #expect(throws: AgentProblem.missing) { try session.consume(review, now: now) }
        #expect(throws: AgentProblem.missing) {
            _ = try session.review(data, revision: 7, visit: visit, now: now)
        }
    }

    @Test func rejectsStaleCatalogueAndExpiredApproval() throws {
        let session = AgentSession<Handle>()
        try add("Rapport", Handle(), to: session)
        let data = try issue(session)
        #expect(throws: AgentProblem.stale) {
            _ = try session.review(data, revision: 8, visit: visit, now: now)
        }
        #expect(throws: AgentProblem.stale) {
            _ = try session.review(data, revision: 7, visit: UUID(), now: now)
        }
        let review = try session.review(data, revision: 7, visit: visit, now: now)
        #expect(throws: AgentProblem.expired) {
            try session.consume(review, now: now.addingTimeInterval(AgentHandoff.lifetime))
        }
    }

    @Test func aNewerHandoffReplacesTheOldOne() throws {
        let session = AgentSession<Handle>()
        try add("Rapport", Handle(), to: session)
        let old = try issue(session)
        let review = try session.review(old, revision: 7, visit: visit, now: now)
        _ = try issue(session)
        #expect(throws: AgentProblem.stale) {
            _ = try session.review(old, revision: 7, visit: visit, now: now)
        }
        #expect(throws: AgentProblem.missing) { try session.consume(review, now: now) }
    }

    @Test func malformedReplyKeepsTheHandoffForCorrection() throws {
        let session = AgentSession<Handle>()
        try add("Rapport", Handle(), to: session)
        let data = try issue(session)
        #expect(throws: AgentHandoff.Failure.invalid) {
            _ = try session.review(Data("{}".utf8), revision: 7, visit: visit, now: now)
        }
        #expect(throws: Never.self) {
            _ = try session.review(data, revision: 7, visit: visit, now: now)
        }
    }

    @Test func changedSelectionInvalidatesTheHandoff() throws {
        let session = AgentSession<Handle>(), first = Handle(), second = Handle()
        try add("Rapport", first, to: session)
        _ = try issue(session)
        try add("Källor", second, to: session)
        #expect(!session.hasHandoff)
        _ = try issue(session)
        session.prune { $0 === first }
        #expect(!session.hasHandoff)
        #expect(session.captures.map(\.label) == ["Källor"])
    }

    @Test func rejectsRepeatedWindowsLabelsAndExcess() throws {
        let session = AgentSession<Handle>(), first = Handle()
        try add("Rapport", first, to: session)
        #expect(throws: AgentProblem.alreadyCaptured) { try add("Annan", first, to: session) }
        #expect(throws: AgentProblem.label) { try add("rapport", Handle(), to: session) }
        for index in 1..<AgentHandoff.maximumWindows { try add("Fönster \(index)", Handle(), to: session) }
        #expect(throws: AgentProblem.full) { try add("Sista", Handle(), to: session) }
    }

    @Test func switchOnlyHandoffWorksOnceWithoutCaptures() throws {
        let session = AgentSession<Handle>()
        let handoff = try session.prepare(
            workspaces: [.init(id: project, name: "Synthetic A", template: .preset(.focus))], now: now)
        session.activate(handoff, revision: 7, visit: visit, display: display)
        let context = try JSONDecoder().decode(Exported.self, from: handoff.context())
        let data = Data(#"{"version":1,"token":"\#(handoff.token)","project":"\#(context.projects[0].id)","windows":[]}"#.utf8)
        let review = try session.review(data, revision: 7, visit: visit, now: now)
        #expect(review.workspace.id == project)
        #expect(review.targets.isEmpty)
        #expect(review.omitted.isEmpty)
        try session.consume(review, now: now)
        #expect(!session.hasHandoff)
        #expect(throws: AgentProblem.missing) { try session.consume(review, now: now) }
    }

    @Test func proposedLayoutStillRequiresTheExactSavedLayout() throws {
        let saved = try ZoneTemplate(name: "Synthetic", widths: [50, 50], heights: [[30, 70], [100]])
        let session = AgentSession<Handle>()
        try add("Rapport", Handle(), to: session)
        let handoff = try session.prepare(
            workspaces: [.init(id: project, name: "Synthetic A", template: saved)], now: now)
        session.activate(handoff, revision: 7, visit: visit, display: display)
        let context = try JSONDecoder().decode(Exported.self, from: handoff.context())
        let data = Data(#"{"version":1,"token":"\#(handoff.token)","project":"\#(context.projects[0].id)","windows":[{"id":"\#(context.windows[0].id)","zone":4}],"layout":{"widths":"40/60","heights":"50/50|20/80"}}"#.utf8)
        let review = try session.review(data, revision: 7, visit: visit, now: now)
        #expect(review.template.widths == [40, 60])
        #expect(review.template.heights == [[50, 50], [20, 80]])
        #expect(review.targets.map(\.zone) == [3])

        #expect(throws: Never.self) { try review.requireCurrent(saved) }
        // Same widths, row count and zone count, but other heights.
        let edited = try ZoneTemplate(name: "Synthetic", widths: [50, 50], heights: [[40, 60], [100]])
        for changed in [edited, review.template, nil] {
            #expect(throws: AgentProblem.stale) { try review.requireCurrent(changed) }
        }
    }

    @Test func previewStatesTemporaryLayoutAndSwitchOnlyEffects() throws {
        let temporary = AgentPreview.message(switching: false, placing: true, temporary: true)
        #expect(temporary.contains("tillfällig"))
        #expect(temporary.contains("sparas inte"))
        #expect(!AgentPreview.message(switching: true, placing: true, temporary: false).contains("tillfällig"))
        #expect(AgentPreview.message(switching: true, placing: false, temporary: false)
            .contains("byter bara arbetsyta"))

        let template = try ZoneTemplate(name: "Synthetic", widths: [40, 60], heights: [[30, 70], [100]])
        let line = AgentPreview.layoutLine(template, temporary: true)
        #expect(line.contains("sparas inte"))
        #expect(line.contains("40/60"))
        #expect(line.contains("30/70 · 100"))
    }

    @Test func rejectsLinkedWindowsAndProjectBrowsers() {
        let active = UUID()
        #expect(AgentProblem.rejection(owner: nil, active: active, browser: false) == nil)
        #expect(AgentProblem.rejection(owner: active, active: active, browser: false) == .alreadyLinked)
        #expect(AgentProblem.rejection(owner: UUID(), active: active, browser: true) == .wrongOwner)
        #expect(AgentProblem.rejection(owner: nil, active: active, browser: true) == .protectedBrowser)
    }
}
