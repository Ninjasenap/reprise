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
        #expect(chosen == ids[1])
    }

    @Test func allTwelveProjectsAreReachable() {
        let ids = makeIDs(12)
        let blocked = DialMode.recallProject.blockedIndex(in: ids, active: ids[0])
        var state = dial(ids, active: 0)
        var visited: [Int] = []
        for _ in ids {
            state.step(backwards: false, at: .zero, blocked: blocked)
            if let candidate = state.candidate { visited.append(candidate) }
        }
        #expect(visited == Array(0..<12))
        #expect(state.page == 1)
        let chosen = state.confirm(blocked: blocked)
        #expect(chosen == ids[11])
    }

    @Test func currentProjectOnSecondPageCanBeReviewed() {
        let ids = makeIDs(12)
        let blocked = DialMode.recallProject.blockedIndex(in: ids, active: ids[6])
        var state = dial(ids, active: 6)
        #expect(state.page == 1)
        state.step(backwards: false, at: .zero, blocked: blocked)
        #expect(state.candidate == 6)
        let chosen = state.confirm(blocked: blocked)
        #expect(chosen == ids[6])
    }

    @Test func cancellationSelectsNothing() {
        let ids = makeIDs(3)
        let blocked = DialMode.recallProject.blockedIndex(in: ids, active: ids[0])
        var state = dial(ids, active: 0)
        state.step(backwards: false, at: .zero, blocked: blocked)
        state.cancel()
        let confirmed = state.confirm(blocked: blocked)
        let clicked = state.click(0, blocked: blocked)
        #expect(state.finished)
        #expect(confirmed == nil)
        #expect(clicked == nil)
    }

    @Test func recallLabelsPromiseReview() {
        let mode = DialMode.recallProject
        #expect(mode.actionName == "Granska projekt")
        #expect(mode.hubLabel(isActive: true) == "GRANSKA")
        #expect(mode.hubLabel(isActive: false) == "GRANSKA")
        #expect(mode.hubDetail(isActive: true, countLabel: "2 fönster") == "2 fönster")
        #expect(mode.sectorLabel(name: "Alfa", isActive: true) == "Granska projektet Alfa")
        #expect(mode.sectorValue(isActive: true, isHot: false, countLabel: "2 fönster") == "Aktivt projekt")
        #expect(mode.announcement(name: "Alfa", isActive: false, countLabel: "2 fönster")
            == "Granska projektet Alfa, 2 fönster")
        #expect(mode.announcement(name: "Alfa", isActive: true, countLabel: "2 fönster")
            == "Granska projektet Alfa, aktivt projekt, 2 fönster")
    }

    @MainActor
    @Test func shortcutOnlyAppearsWhenOfferedForSwitching() throws {
        let project = try ProjectBook(names: ["Alfa"]).projects[0]
        let item = DialItem(project: project, apps: [])
        #expect(KompassView(item: item).recallHint == nil)
        #expect(KompassView(item: item, allowsRecall: true).recallHint == "R · Granska projekt")
        #expect(KompassView(item: item, mode: .moveWindow, allowsRecall: true).recallHint == nil)
        #expect(KompassView(item: item, mode: .recallProject, allowsRecall: true).recallHint == nil)
    }

    @Test func moveAndSwitchLabelsAreUnchanged() {
        let move = DialMode.moveWindow
        #expect(move.actionName == "Flytta fönster")
        #expect(move.hubLabel(isActive: false) == "FLYTTA TILL")
        #expect(move.hubDetail(isActive: true, countLabel: "2 fönster") == "Välj målprojekt")
        #expect(move.sectorLabel(name: "Alfa", isActive: true) == "Alfa")
        #expect(move.sectorLabel(name: "Alfa", isActive: false) == "Flytta fönstret till Alfa")

        let change = DialMode.switchProject
        #expect(change.actionName == "Byt projekt")
        #expect(change.hubLabel(isActive: false) == "BYT TILL")
        #expect(change.hubLabel(isActive: true) == "BYT PROJEKT")
        #expect(change.sectorLabel(name: "Alfa", isActive: true) == "Alfa")
        #expect(change.sectorLabel(name: "Alfa", isActive: false) == "Byt till Alfa")
    }
}
