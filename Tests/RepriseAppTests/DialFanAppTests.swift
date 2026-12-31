import AppKit
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

@Suite(.serialized)
@MainActor
struct DialFanAppTests {
    init() { _ = NSApplication.shared }

    private final class Token {}

    private func rule(_ id: String, _ workspaces: [UUID], zones: [UUID: Int] = [:], location: String = "") throws -> DurableLink {
        let app = try #require(LinkApp(bundleID: id, location: location, team: "ABCDE12345",
                                       requirement: "identifier \"\(id)\" and anchor apple generic"))
        let display = UUID().uuidString
        let saved = try zones.mapValues {
            try #require(SharedZone(display: display, template: .preset(.thirds), index: $0))
        }
        return try #require(DurableLink(app: app, workspaces: Set(workspaces), zones: saved))
    }

    private let icons = AppIcons { key in
        key.bundleID == "test.missing" ? nil : .init(name: "App " + key.bundleID.suffix(1), icon: NSImage())
    }

    // MARK: Content

    @Test func zonesComeFirstAndWindowsOfOneAppAreNumberedInThatOrder() {
        let windows = DialWindow.arranged([
            DialWindow(app: "Chat", handle: Token(), serial: 4),
            DialWindow(app: "Text", zone: 3, handle: Token(), serial: 1),
            DialWindow(app: "Text", zone: 1, handle: Token(), serial: 3),
            DialWindow(app: "Closed", zone: 1),
            DialWindow(app: "Text", handle: Token(), serial: 2)
        ])
        #expect(windows.map(\.name) == ["Text 1", "Closed", "Text 2", "Text 3", "Chat"])
        #expect(windows.map(\.zone) == [1, 1, 3, nil, nil])
        #expect(DialFanView.labels(windows) == ["Text 1", "Closed", "Text 2", "Text 3", "Chat"])
    }

    @Test func theMenuUsesTheSameNumbers() {
        func row(_ zone: Int?, _ serial: Int) -> LocalWindow<Token> {
            LocalWindow(handle: Token(), app: "Text", zone: zone, pinned: false, others: [], serial: serial)
        }
        #expect(LocalWindow.numbered([row(nil, 1), row(2, 3), row(1, 2)]).map(\.number) == [3, 2, 1])
    }

    @Test func longNamesAreShortenedLikeWorkspaces() {
        let names = ["Synthetic Planner Editor", "Synthetic Reader Editor"]
        let labels = DialFanView.labels(DialWindow.arranged([
            DialWindow(app: names[0], zone: 1), DialWindow(app: names[1], zone: 2), DialWindow(app: names[1], zone: 3)
        ]))
        let short = SectorName.labels(names)
        #expect(short != names && labels == [short[0], short[1] + " 1", short[1] + " 2"])
    }

    @Test func closedAppsAreAddedOnlyWhereTheyBelong() throws {
        let book = try ProjectBook(names: ["Alfa", "Beta"])
        let here = book.projects[0].id, there = book.projects[1].id
        let open = DialWindow(app: "App 1", bundleID: "Test.App1", zone: 1, handle: Token(), serial: 1)
        let item = DialItem(project: book.projects[0], windows: [open], snapshot: true)
        let rules = try [rule("TEST.app1", [here]), rule("test.app2", [here, there], zones: [here: 2, there: 0]),
                         rule("test.app3", [there]), rule("test.app4", [here]), rule("test.app5", [here]),
                         rule("test.missing", [here]), rule("test.app6", [here])]
        let result = item.adding(rules, running: { $0.bundleID == "test.app4" }, removed: { $0.bundleID == "test.app5" },
                                 icons: icons, soleLocation: { "/Applications/\($0).app" })
        #expect(result.windows.map(\.app) == ["App 1", "App 2", "App 4", "App 6"])
        #expect(result.windows.map(\.closed) == [false, true, true, true])
        // Running without a window here looks the same but is not called closed.
        #expect(result.windows.map(\.running) == [false, false, true, false])
        #expect(result.windows.map(\.zone) == [1, 3, nil, nil])
        #expect(result.countLabel == "4 kopplingar")
        // The written review names open windows only.
        #expect(result.apps == ["App 1"])
    }

    @Test func aWindowSuppressesOnlyItsOwnCopyInTheFan() throws {
        let project = try ProjectBook(names: ["Alfa", "Beta"]).projects[0]
        let id = "test.app"
        let first = try rule(id, [project.id], location: "/Applications/One.app")
        let second = try rule(id, [project.id], location: "~/Applications/Two.app")
        let removed = try rule(id, [project.id], location: "~/Applications/Three.app")
        let open = DialWindow(app: "One", bundleID: id, handle: Token(), appKey: first.key)
        let item = DialItem(project: project, windows: [open])
        let result = item.adding([first, second, removed], running: { $0 == second.app }, removed: { $0 == removed.app },
                                 icons: icons, soleLocation: { _ in nil })
        #expect(result.windows.compactMap(\.appKey) == [first.key, second.key])
        #expect(result.windows.map(\.closed) == [false, true])
        #expect(result.windows.map(\.running) == [false, true])
    }

    @Test func aLegacyLinkRequiresOneLocationAndNoMatchingOrdinaryWindow() throws {
        let project = try ProjectBook(names: ["Alfa", "Beta"]).projects[0]
        let id = "com.microsoft.edgemac"
        let link = try rule(id, [project.id])
        let key = AppKey(bundleID: id, location: "/Applications/Edge.app")
        func fan(_ windows: [DialWindow], location: String?) -> [DialWindow] {
            DialItem(project: project, windows: windows)
                .adding([link], running: { _ in false }, removed: { _ in false }, icons: icons,
                        soleLocation: { _ in location }).windows
        }
        #expect(fan([], location: nil).isEmpty)
        #expect(fan([], location: key.location).first?.appKey == link.key)
        var window = DialWindow(app: "Edge", bundleID: id, handle: Token(), appKey: key)
        #expect(fan([window], location: key.location).map(\.closed) == [false])
        window.ownKey = "pid:7"
        #expect(fan([window], location: key.location).map(\.closed) == [false, true])
    }

    /// Closed, or hidden with Command + H, but the app is still running.
    @Test func aWindowThatIsNotInViewIsNotShownAsOpen() throws {
        let book = try ProjectBook(names: ["Alfa", "Beta"]), here = book.projects[0].id
        let open = Token(), gone = Token(), pinned = Token()
        let item = DialItem(project: book.projects[0], windows: [
            DialWindow(app: "App 1", bundleID: "test.app1", handle: open, serial: 1),
            DialWindow(app: "App 2", bundleID: "test.app2", handle: gone, serial: 2),
            DialWindow(app: "App 3", bundleID: "test.app3", pinned: true, handle: pinned, serial: 3)
        ], snapshot: true)
        let result = item.inView { $0 === open }
            .adding([try rule("test.app2", [here])], running: { _ in true }, removed: { _ in false },
                    icons: icons, soleLocation: { "/Applications/\($0).app" })
        #expect(result.windows.map(\.app) == ["App 1", "App 3", "App 2"])
        #expect(result.windows.map(\.closed) == [false, false, true])
    }

    @Test func iconsAreReadOncePerCopy() {
        var reads = 0
        let icons = AppIcons { _ in reads += 1; return .init(name: "A", icon: NSImage()) }
        _ = icons.entry(for: .legacy("test.a"))
        _ = icons.entry(for: .legacy("TEST.A"))
        #expect(reads == 1)
        _ = icons.entry(for: AppKey(bundleID: "test.a", location: "/Applications/One.app"))
        _ = icons.entry(for: AppKey(bundleID: "TEST.A", location: "/Applications/ONE.app"))
        _ = icons.entry(for: AppKey(bundleID: "test.a", location: "/Applications/Two.app"))
        #expect(reads == 3)
    }

    @Test func voiceOverHearsAppZoneStateAndPosition() {
        let open = DialWindow(app: "Text", zone: 2, pinned: true, handle: Token(), number: 1)
        #expect(open.announcement(0, of: 3) == "Text 1, zon 2, fäst, öppen, 1 av 3")
        #expect(open.detail == "Zon 2 · Fäst")
        #expect(DialWindow(app: "Chat").announcement(2, of: 3) == "Chat, utan zon, stängd, öppnas, 3 av 3")
        #expect(DialWindow(app: "Chat").detail == "Stängd app")
        let running = DialWindow(app: "Chat", running: true)
        #expect(running.detail == "Inget kopplat fönster")
        #expect(running.announcement(0, of: 1) == "Chat, utan zon, inget kopplat fönster, visas, 1 av 1")
    }

    // MARK: Choice

    private final class Log {
        var workspaces: [UUID] = []
        var windows: [(id: UUID, name: String)] = []
    }

    private func dial(_ mode: DialMode = .switchProject, held: Bool = false, pointer: @escaping () -> CGPoint = { .zero })
        throws -> (DialController, Log, [UUID]) {
        let book = try ProjectBook(names: ["Alfa", "Beta", "Gamma", "Delta"])
        let items = book.projects.map { project in
            DialItem(project: project, windows: ["A", "B", "C"].map { DialWindow(app: $0, handle: Token()) })
        }
        let dial = DialController(pointer: pointer), log = Log()
        dial.prepareForTesting(items, active: book.active, held: held, mode: mode, onRecall: nil,
                               onWindow: { log.windows.append(($0, $1.app)) }, onSelect: { log.workspaces.append($0) })
        return (dial, log, items.map(\.id))
    }

    private let up: UInt16 = 126, down: UInt16 = 125, right: UInt16 = 124, left: UInt16 = 123, enter: UInt16 = 36

    @Test func arrowsGoOutIntoTheFanAndChooseOneWindow() throws {
        let (dial, log, ids) = try dial()
        for key in [right, right, up, right, enter, enter] { dial.key(key) }
        #expect(log.windows.map(\.id) == [ids[1]] && log.windows.map(\.name) == ["C"])
        #expect(log.workspaces.isEmpty)
    }

    @Test func downReturnsToTheWorkspace() throws {
        let (dial, log, ids) = try dial()
        for key in [right, right, up, left, down, enter] { dial.key(key) }
        #expect(log.windows.isEmpty && log.workspaces == [ids[1]])
    }

    @Test(arguments: [DialMode.moveWindow, .recallProject])
    func otherModesOnlyShowTheFan(mode: DialMode) throws {
        let (dial, log, ids) = try dial(mode)
        dial.key(right)
        dial.key(right)
        let target = try #require(dial.stateForTesting?.candidate)
        dial.key(up)
        #expect(dial.stateForTesting?.window == nil && dial.stateForTesting?.open == target)
        let icon = try #require(dial.stateForTesting?.fan(of: target).position(of: 0))
        #expect(dial.press(at: icon))
        #expect(log.windows.isEmpty && log.workspaces == [ids[target]])
    }

    @Test func aPressChoosesTheIconTheWorkspaceOrCancels() throws {
        for part in ["icon", "edge", "outside", "ring"] {
            let (dial, log, ids) = try dial()
            dial.key(right)
            dial.key(right)
            let fan = try #require(dial.stateForTesting?.fan(of: 1))
            let icon = try #require(fan.position(of: 2))
            switch part {
            case "icon":
                #expect(dial.press(at: icon))
                #expect(log.windows.map(\.name) == ["C"] && log.windows.map(\.id) == [ids[1]])
            case "edge":
                #expect(dial.press(at: CGPoint(x: 220 + 219, y: 220)))
                #expect(log.workspaces == [ids[1]] && log.windows.isEmpty)
            case "outside":
                #expect(dial.press(at: CGPoint(x: 220 - 270, y: 220)))
                #expect(log.workspaces.isEmpty && log.windows.isEmpty && dial.stateForTesting == nil)
            default:
                // The ring's own buttons take it.
                #expect(!dial.press(at: CGPoint(x: 370, y: 220)) && dial.stateForTesting != nil)
            }
        }
    }

    @Test func releasingTheKeyOverAnIconChoosesIt() throws {
        final class Mouse { var point = CGPoint.zero }
        let mouse = Mouse()
        let (dial, log, ids) = try dial(held: true, pointer: { mouse.point })
        // The hidden panel has its lower left corner at the origin and no height, so y is mirrored.
        func move(_ x: CGFloat, _ y: CGFloat) {
            let origin = dial.originForTesting
            mouse.point = CGPoint(x: origin.x + x, y: origin.y - y)
            dial.tickForTesting()
        }
        move(332, 196)
        #expect(dial.stateForTesting?.open == 1)
        let icon = try #require(dial.stateForTesting?.fan(of: 1).position(of: 0))
        move(icon.x, icon.y)
        #expect(log.windows.isEmpty && log.workspaces.isEmpty)
        dial.release()
        #expect(log.windows.map(\.id) == [ids[1]] && log.windows.map(\.name) == ["A"])
    }

    // MARK: Delivery

    @Test func aWindowIsReachedOnlyAfterItsWorkspace() throws {
        struct Refused: Error {}
        var calls: [String] = []
        func reach(front: Bool, forward: Bool, change: (() throws -> Void)?) throws -> Bool {
            calls = []
            return try AppDelegate.reach(change: change, inFront: { calls.append("front"); return front },
                                         forward: { calls.append("forward"); return forward })
        }
        #expect(try reach(front: true, forward: false) { calls.append("switch") } && calls == ["switch", "front"])
        #expect(try reach(front: false, forward: true, change: nil) && calls == ["front", "forward"])
        #expect(try !reach(front: false, forward: false) { calls.append("switch") })
        #expect(throws: Refused.self) { try reach(front: false, forward: true) { throw Refused() } }
        #expect(calls.isEmpty)
        #expect(AppDelegate.windowGone("Text 2", switched: true)
            == "Arbetsytan byttes, men Text 2 kunde inte tas fram. Fönstret kan ha stängts.")
    }

    @Test func onlyTheChosenCopyCanComeForward() {
        let visit = UUID()
        let one = AppKey(bundleID: "test.app", location: "/Applications/One.app")
        let two = AppKey(bundleID: "test.app", location: "/Applications/Two.app")
        let awaited = AwaitedApp(appKey: one, visit: visit)
        #expect(awaited.isStillWanted(one, visit: visit, presses: 7))
        #expect(!awaited.isStillWanted(two, visit: visit, presses: 7))
        #expect(!awaited.isStillWanted(.legacy(one.bundleID), visit: visit, presses: 7))
    }

    @Test func anOpenedAppComesForwardOnlyWhileTheUserWaits() {
        let visit = UUID()
        var awaited = AwaitedApp(appKey: .legacy("test.App"), visit: visit)
        // Linked before the settling time, whether or not the choice's own press has been counted.
        #expect(awaited.isStillWanted(.legacy("TEST.app"), visit: visit, presses: 7))
        #expect(awaited.isStillWanted(.legacy("test.app"), visit: visit, presses: 8))
        #expect(!awaited.isStillWanted(.legacy("test.other"), visit: visit, presses: 7))
        #expect(!awaited.isStillWanted(.legacy("test.app"), visit: UUID(), presses: 7))
        awaited.settle(8)
        #expect(awaited.isStillWanted(.legacy("test.app"), visit: visit, presses: 8))
        // Only one time is right. A later press must cancel.
        awaited.settle(9)
        #expect(!awaited.isStillWanted(.legacy("test.app"), visit: visit, presses: 9))
        #expect(!awaited.isStillWanted(.legacy("test.app"), visit: UUID(), presses: 8))
    }

    /// macOS counts the click or Return that made the choice 70 to 430 ms late.
    @Test func theChoicesOwnPressIsNeverNewInput() {
        func input(_ presses: UInt32) -> InputCount { InputCount(presses: presses, secondsSince: 0.1) }
        let start = ContinuousClock.now
        var links = AutomaticLinkGate(), minimized = MinimizeGate()
        func changed(_ presses: UInt32, _ time: Duration) -> LinkVerdict {
            links.verdict(event: start + time, launching: false, input: input(presses), now: start + time + .seconds(1))
        }
        links.mark(input(7), now: start)
        minimized.mark(input(7), now: start)
        #expect(changed(8, .milliseconds(300)) == .refuse(.settling))
        links.settle(input(8))
        minimized.settle(input(8))
        #expect(changed(8, .seconds(1)) == .refuse(.noInput) && !minimized.accepts(input(8), now: start + .seconds(3)))
        // A second, real press counts, and the quiet time has not been extended.
        #expect(changed(9, .seconds(1)) == .accept && minimized.accepts(input(9), now: start + .seconds(2)))
        #expect(minimized.generation == 1)
    }

    #if DEBUG
    @Test func aLatePressSettlesWithItsOwnChoiceOnly() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let delegate = AppDelegate(testing: try Desktop(directory: root))
        let visit = UUID()
        func input(_ presses: UInt32) -> InputCount { InputCount(presses: presses, secondsSince: 0) }
        func wanted(_ presses: UInt32) -> Bool? {
            delegate.awaitedApp?.isStillWanted(.legacy("test.app"), visit: visit, presses: presses)
        }
        delegate.automaticLinks.gate.mark(input(7))
        delegate.minimizedLinks.gate.mark(input(7))
        delegate.awaitedApp = AwaitedApp(appKey: .legacy("test.app"), visit: visit)
        let choice = delegate.settleChoice(after: .zero, input: { input(8) })
        // Before the count has settled, no focus change is the user's.
        #expect(delegate.automaticLinks.gate.verdict(event: .now, launching: false, input: input(8)) == .refuse(.settling))
        await choice.value
        await delegate.automaticLinks.waitForSettling()
        #expect(wanted(8) == true && wanted(9) == false)
        let later = ContinuousClock.now + .seconds(1)
        #expect(delegate.automaticLinks.gate.verdict(event: later, launching: false, input: input(8), now: later + .seconds(1))
            == .refuse(.noInput))
        #expect(!delegate.minimizedLinks.gate.accepts(input(8), now: .now + .seconds(3)))
        // A new choice of the same app waits for its own press.
        delegate.awaitedApp = AwaitedApp(appKey: .legacy("test.app"), visit: visit)
        let first = delegate.settleChoice(after: .zero, input: { input(9) })
        delegate.awaitedApp = AwaitedApp(appKey: .legacy("test.app"), visit: visit)
        await first.value
        #expect(wanted(10) == true)
    }
    #endif

    @Test func aChosenAppOpensEvenWhenReopeningIsOff() async throws {
        let suite = "DialFanAppTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var opened: [String] = []
        let runner = ResumeRunner(running: { _ in false }, verify: { app in
            ResumeTarget(url: URL(fileURLWithPath: "/Applications/\(app.bundleID).app"),
                         executable: URL(fileURLWithPath: "/Applications/Synthetic"),
                         stamp: .init(bundleDevice: 1, bundleInode: 2, device: 1, inode: 3, size: 4, seconds: 5,
                                      nanoseconds: 6))
        }, open: { app, _ in
            opened.append(app.bundleID)
            return nil
        })
        let service = ResumeService(runner: runner, defaults: defaults, delay: .zero)
        service.setEnabled(false)
        let app = try rule("test.app1", [UUID()]).app
        await withCheckedContinuation { done in
            service.open(app, stillCurrent: { true }, wanted: { _ in true },
                         link: { _, _ in true }, finished: { _ in done.resume() })
            #expect(service.isBusy)
        }
        for _ in 0..<100 where service.isBusy { await Task.yield() }
        #expect(opened == ["test.app1"] && !service.isBusy)
    }
}
