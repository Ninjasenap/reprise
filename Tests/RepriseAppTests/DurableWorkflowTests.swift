import CoreGraphics
import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// Save, reload, restore and switch with synthetic windows. Only a private temporary folder is touched.
@MainActor
struct DurableWorkflowTests {
    private final class Window {
        var frame = CGRect(x: 40, y: 30, width: 500, height: 400)
        var minimized = false
        var moves = 0
    }

    private let a = UUID()
    private let b = UUID()
    private let c = UUID()
    private let display = "11111111-2222-3333-4444-555555555555"
    private let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let start = CGRect(x: 40, y: 30, width: 500, height: 400)
    private let frameA = CGRect(x: 260, y: 320, width: 370, height: 480)
    private let frameB = CGRect(x: 630, y: 400, width: 370, height: 200)

    private func layout(_ widths: [Int] = [26, 37, 37],
                        _ heights: [[Int]] = [[100], [60, 40], [25, 25, 50]]) throws -> ZoneTemplate {
        try ZoneTemplate(name: "Arbete", widths: widths, heights: heights)
    }

    /// Belongs to A and B: upper middle zone in A, second right zone in B.
    private func sharedLink() throws -> DurableLink {
        let id = "test.synthetic.shared"
        let app = try #require(LinkApp(bundleID: id, team: "ABCDE12345",
                                         requirement: "identifier \"\(id)\" and anchor apple generic"))
        let template = try layout()
        let zoneA = try #require(SharedZone(display: display, template: template, index: 1))
        let zoneB = try #require(SharedZone(display: display, template: template, index: 4))
        return try #require(DurableLink(app: app, workspaces: [a, b], zones: [a: zoneA, b: zoneB]))
    }

    /// Saves through one store and reads the eligible rule back through a new one.
    private func reloaded(_ link: DurableLink, known: Set<UUID>) throws -> DurableLink {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }

        let live = RestoreRules.Plan(workspaces: link.workspaces, zones: link.zones)
        try AutoLink(store: DurableStore(directory: root))
            .commit(link.app, live: live, removed: [], hadRule: false, known: link.workspaces)

        let rules = try DurableStore(directory: root).load()
        #expect(rules == [link])
        #expect(RestoreRules.eligible(rules, active: b, known: known, everywhere: false).isEmpty == !known.contains(b))
        #expect(RestoreRules.eligible(rules, active: c, known: known, everywhere: false).isEmpty)
        return try #require(RestoreRules.eligible(rules, active: a, known: known, everywhere: false).first)
    }

    /// A new group stands in for a restarted Reprise.
    private func restored(_ window: Window, known: Set<UUID>, from active: UUID? = nil) throws -> WindowGroup<Window> {
        let rule = try reloaded(try sharedLink(), known: known)
        let group = WindowGroup<Window>()
        try Desktop.adopt(window, plan: RestoreRules.plan(rule, known: known), active: active ?? a, group: group)
        #expect(window.frame == start)
        #expect(!window.minimized)
        return group
    }

    /// Runs the real transition, then models the placement step, which is private to Desktop.
    private func switchTo(_ id: UUID, _ group: WindowGroup<Window>, display: String? = nil,
                          template: ZoneTemplate) throws {
        try group.transition(to: id, read: { $0.minimized }, write: { $0.minimized = $1 }, commit: {})
        for window in group.members(in: id) where !window.minimized {
            guard let target = group.zone(of: window, in: id)?
                .destination(display: display ?? self.display, template: template, area: area),
                target != window.frame else { continue }
            window.frame = target
            window.moves += 1
        }
    }

    @Test func savedSharingSurvivesARestartAndFollowsEachWorkspace() throws {
        let window = Window()
        let group = try restored(window, known: [a, b, c])
        let template = try layout()
        #expect(group.isMember(window, of: a) && group.isMember(window, of: b))

        try switchTo(b, group, template: template)
        #expect(!window.minimized)
        #expect(window.frame == frameB)

        try switchTo(a, group, template: template)
        #expect(!window.minimized)
        #expect(window.frame == frameA)

        try switchTo(c, group, template: template)
        #expect(window.minimized)
        #expect(window.frame == frameA)
        #expect(window.moves == 2)

        // Returning straight from C shows the window in B's own zone.
        try switchTo(b, group, template: template)
        #expect(!window.minimized)
        #expect(window.frame == frameB)
        #expect(window.moves == 3)
    }

    @Test func theLinkIsTheSameWhereverRepriseStarts() throws {
        for active in [a, b, c] {
            let window = Window()
            let group = try restored(window, known: [a, b, c], from: active)
            let template = try layout()
            #expect(group.isMember(window, of: a) && group.isMember(window, of: b) && !group.isMember(window, of: c))
            try switchTo(c, group, template: template)
            #expect(window.minimized)
            try switchTo(b, group, template: template)
            #expect(!window.minimized && window.frame == frameB)
            try switchTo(a, group, template: template)
            #expect(!window.minimized && window.frame == frameA)
        }
    }

    @Test func aRemovedWorkspaceLeavesTheOthersAlone() throws {
        let window = Window()
        let group = try restored(window, known: [a, c])
        let template = try layout()
        #expect(group.shares(of: window).isEmpty && group.zone(of: window, in: b) == nil)
        for id in [b, c] {
            try switchTo(id, group, template: template)
            #expect(window.minimized)
        }
        // The only remaining workspace keeps its zone.
        try switchTo(a, group, template: template)
        #expect(!window.minimized && window.frame == frameA && window.moves == 1)
    }

    @Test func anotherStructureOrDisplayNeverMovesTheWindow() throws {
        let window = Window()
        let group = try restored(window, known: [a, b, c])
        let columns = try layout([50, 50], [[60, 40], [25, 25, 50]])
        let rows = try layout([26, 37, 37], [[100], [50, 25, 25], [50, 50]])

        for template in [columns, rows] {
            for id in [b, a] {
                try switchTo(id, group, template: template)
                #expect(!window.minimized)
            }
        }
        try switchTo(b, group, display: "AAAAAAAA-2222-3333-4444-555555555555", template: try layout())
        #expect(!window.minimized)
        #expect(window.frame == start)
        #expect(window.moves == 0)

        // The saved choice itself is intact and applies once the layout matches again.
        try switchTo(b, group, template: try layout())
        #expect(window.frame == frameB)
        #expect(window.moves == 1)
    }
}
