import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

struct DialRecallModeTests {
    private let diameter: CGFloat = 392

    private func makeIDs(_ count: Int) -> [UUID] { (0..<count).map { _ in UUID() } }

    private func dial(_ ids: [UUID], active: Int) -> Krans {
        Krans(ids: ids, active: ids[active], diameter: diameter,
              opening: CGPoint(x: diameter / 2, y: diameter / 2))
    }

    @Test func currentProjectCanBeReviewed() {
        let ids = makeIDs(3)
        let mode = DialMode.recallProject
        let blocked = mode.blockedIndex(in: ids, active: ids[1])
        #expect(blocked == nil)
        #expect(mode.allows(ids[1], active: ids[1]))
        #expect(mode.hasTarget(in: [ids[1]], active: ids[1]))

        var state = dial(ids, active: 1)
        let chosen = state.click(1, blocked: blocked)
        #expect(chosen?.id == ids[1])
    }

    @Test func allTwelveProjectsAreReachable() {
        let ids = makeIDs(12)
        let blocked = DialMode.recallProject.blockedIndex(in: ids, active: ids[0])
        var state = dial(ids, active: 0)
        var visited: [Int] = []
        for _ in ids {
            state.step(backwards: false, blocked: blocked)
            if let candidate = state.candidate { visited.append(candidate) }
        }
        #expect(visited == Array(0..<12))
        #expect(state.page == 1)
        let chosen = state.confirm(blocked: blocked)
        #expect(chosen?.id == ids[11])
    }

    @Test func currentProjectOnSecondPageCanBeReviewed() {
        let ids = makeIDs(12)
        let blocked = DialMode.recallProject.blockedIndex(in: ids, active: ids[6])
        var state = dial(ids, active: 6)
        #expect(state.page == 1)
        state.step(backwards: false, blocked: blocked)
        #expect(state.candidate == 6)
        let chosen = state.confirm(blocked: blocked)
        #expect(chosen?.id == ids[6])
    }

    @Test func cancellationSelectsNothing() {
        let ids = makeIDs(3)
        let blocked = DialMode.recallProject.blockedIndex(in: ids, active: ids[0])
        var state = dial(ids, active: 0)
        state.step(backwards: false, blocked: blocked)
        state.cancel()
        let confirmed = state.confirm(blocked: blocked)
        let clicked = state.click(0, blocked: blocked)
        #expect(state.finished)
        #expect(confirmed == nil)
        #expect(clicked == nil)
    }

    @Test func recallLabelsPromiseReview() {
        let mode = DialMode.recallProject
        #expect(mode.actionName == "Granska arbetsyta")
        #expect(mode.hubLabel(isActive: true) == "GRANSKA")
        #expect(mode.hubLabel(isActive: false) == "GRANSKA")
        #expect(mode.hubDetail(isActive: true, countLabel: "2 fönster") == "2 fönster")
        #expect(mode.sectorLabel(name: "Alfa", isActive: true) == "Granska arbetsytan Alfa")
        #expect(mode.sectorValue(isActive: true, isHot: false, countLabel: "2 fönster") == "Aktiv arbetsyta")
        #expect(mode.announcement(name: "Alfa", isActive: false, countLabel: "2 fönster")
            == "Granska arbetsytan Alfa, 2 fönster")
        #expect(mode.announcement(name: "Alfa", isActive: true, countLabel: "2 fönster")
            == "Granska arbetsytan Alfa, aktiv arbetsyta, 2 fönster")
    }

    @MainActor
    @Test func theHubOffersReviewOnlyForAHighlightedWorkspaceWhenSwitching() throws {
        let book = try ProjectBook(names: ["Alfa", "Beta"])
        let items = book.projects.map { DialItem(project: $0, windows: [DialWindow(app: "Editor")]) }
        func hint(_ mode: DialMode, allows: Bool, prepare: (inout Krans) -> Void) -> String? {
            var state = Krans(ids: items.map(\.id), active: book.active, diameter: diameter, opening: .zero,
                              windows: [1, 1])
            prepare(&state)
            return KransView(items: items, active: book.active, state: state, mode: mode, allowsRecall: allows,
                             select: { _ in }, changePage: {}, cancel: {}).recallHint
        }
        let step: (inout Krans) -> Void = { $0.step(backwards: false) }
        #expect(hint(.switchProject, allows: true, prepare: step) == "R · Granska arbetsyta")
        #expect(hint(.switchProject, allows: true) { _ in } == nil)
        #expect(hint(.switchProject, allows: true) { $0.enterFan() } == nil)
        #expect(hint(.switchProject, allows: false, prepare: step) == nil)
        #expect(hint(.moveWindow, allows: true, prepare: step) == nil)
        #expect(hint(.recallProject, allows: true, prepare: step) == nil)
    }

    @MainActor
    @Test func snapshotCountsDescribeLinks() throws {
        let project = try ProjectBook(names: ["Studio"]).projects[0]
        for (number, title) in ["Inga kopplingar", "1 koppling", "2 kopplingar"].enumerated() {
            let windows = Array(repeating: DialWindow(app: "Sample"), count: number)
            #expect(DialItem(project: project, windows: windows, snapshot: true).countLabel == title)
        }
        #expect(DialItem(project: project, windows: [DialWindow(app: "Sample")]).countLabel == "1 fönster")
    }

    @Test func moveAndSwitchLabelsAreUnchanged() {
        let move = DialMode.moveWindow
        #expect(move.actionName == "Flytta fönster")
        #expect(move.hubLabel(isActive: false) == "FLYTTA TILL")
        #expect(move.hubDetail(isActive: true, countLabel: "2 fönster") == "Välj arbetsyta")
        #expect(move.sectorLabel(name: "Alfa", isActive: true) == "Alfa")
        #expect(move.sectorLabel(name: "Alfa", isActive: false) == "Flytta fönstret till Alfa")

        let change = DialMode.switchProject
        #expect(change.actionName == "Byt arbetsyta")
        #expect(change.hubLabel(isActive: false) == "BYT TILL")
        #expect(change.hubLabel(isActive: true) == "BYT ARBETSYTA")
        #expect(change.sectorLabel(name: "Alfa", isActive: true) == "Alfa")
        #expect(change.sectorLabel(name: "Alfa", isActive: false) == "Byt till Alfa")
    }
}
