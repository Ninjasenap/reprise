import AppKit
import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

@MainActor
private final class Window: WorkspaceAppWindow {
    let app: Int
    var minimized = false
    var hidden = false
    init(_ app: Int) { self.app = app }
    var applicationEnded: Bool { false }
    func sameApplication(as other: Window) -> Bool { app == other.app }
    func applicationHidden() throws -> Bool { hidden }
    func applicationConcealed() throws -> Bool { hidden }
    func setApplicationHidden(_ value: Bool, members: [Window]) throws { hidden = value }
}

/// A desktop with fake windows and its own clock. It uses the real rules for input, for the window in front, for the
/// second press and for links, so that a whole sequence can be repeated on several workspaces.
@MainActor
private final class Stage {
    let group = WindowGroup<Window>()
    let workspaces = (0..<4).map { _ in UUID() }
    var active: UUID
    var front: Window?
    var presses: UInt32 = 0
    var now = ContinuousClock.now
    var gate = AutomaticLinkGate()
    var standing = StandingWindow<Window>()
    var unlinking = UnlinkRequest<Window>()
    /// Things that happen while a window is being followed.
    var events: [(at: ContinuousClock.Instant, run: () -> Void)] = []
    var busy = false, own = false
    /// Looks that the app does not answer.
    var silent = 0
    var failures = 0

    init() { active = workspaces[0] }

    func after(_ delay: Duration, _ run: @escaping () -> Void) { events.append((now + delay, run)) }

    func wait(_ time: Duration) {
        let end = now + time
        for event in events.filter({ $0.at <= end }).sorted(by: { $0.at < $1.at }) {
            now = event.at
            event.run()
        }
        events.removeAll { $0.at <= end }
        now = end
    }

    private func input() -> InputCount { InputCount(presses: presses, secondsSince: 0) }

    func mark() {
        gate.mark(input(), now: now)
        after(AutomaticLinkGate.settling) { [self] in gate.settle(input()) }
    }

    func go(to id: UUID) throws {
        presses += 1
        try group.transition(to: id, read: { $0.minimized }, write: { $0.minimized = $1 }, commit: {})
        active = id
        front = group.members(in: id).first
        mark()
        standing.set(nil, pid: nil)
        after(AutomaticLinkGate.settling) { [self] in standing.set(front, pid: front.map { pid_t($0.app) }) }
    }

    /// A click in the Dock. macOS counts it only after `late`.
    func bring(_ window: Window, late: Duration = .milliseconds(300)) async -> LinkOutcome {
        let back = window.minimized
        after(late) { [self] in presses += 1 }
        window.minimized = false
        window.hidden = false
        return await comesForward(window, back: back)
    }

    func comesForward(_ window: Window, back: Bool = false) async -> LinkOutcome {
        front = window
        standing.activated(pid_t(window.app))
        return await check(event: now, back: back).run()
    }

    func check(event: ContinuousClock.Instant, back: Bool) -> LinkCheck<Window> {
        let start = active
        return LinkCheck(
            judge: { [self] in gate.verdict(event: event, launching: false, broughtBack: back, input: input(), now: now) },
            place: { [self] in
                if active != start { return .changed }
                if own { return .own }
                return front == nil ? .gone : .here
            },
            busy: { [self] in busy },
            focused: { [self] in
                if silent > 0 { silent -= 1; return nil }
                return front.flatMap { $0.minimized || $0.hidden ? nil : $0 }
            },
            same: { $0 === $1 },
            standing: { [self] in back ? false : !standing.isPassed(by: $0, same: { $0 === $1 }) },
            link: { [self] window in
                if let code = Desktop.automaticRefusal(of: window, in: active, group: group, reserved: false) {
                    return .refused(code)
                }
                if failures > 0 { failures -= 1; return Desktop.automaticOutcome(of: Desktop.Problem.notVisible) }
                link(window)
                return .linked("")
            },
            pause: { [self] in wait($0) })
    }

    private func link(_ window: Window) {
        if let owner = group.owner(of: window) { try? group.setShared(window, with: active, true, in: owner) }
        else { group.bind(window, to: active) }
    }

    enum Press { case linked, asked, unlinked }

    /// Hyper + W on the window in front.
    func command() throws -> Press {
        presses += 1
        defer { mark() }
        let window = try #require(front)
        guard try Desktop.linkAction(for: window, in: active, group: group) == .unlink else {
            link(window)
            return .linked
        }
        guard unlinking.confirm(window, in: active, now: now, same: { $0 === $1 }) else { return .asked }
        try group.unlink(window, from: active)
        try group.putAway(window, read: { $0.minimized }, write: { $0.minimized = $1 })
        standing.set(nil, pid: nil)
        front = nil
        return .unlinked
    }
}

/// Linking what the user brings forward. No real window, input or time is used.
@MainActor
struct LinkCheckTests {
    private let stage = Stage()

    private func prepared() throws -> Window {
        try stage.go(to: stage.workspaces[1])
        stage.wait(.seconds(5))
        return Window(1)
    }

    @Test func theSameSequenceGivesTheSameResultOnEveryWorkspace() async throws {
        for round in 0..<2 {
            for (index, workspace) in stage.workspaces.enumerated() {
                try stage.go(to: workspace)
                stage.wait(.seconds(4))
                let window = Window(100 * round + index), group = stage.group
                // The click in the Dock is the first press since the switch and is counted late.
                #expect(await stage.bring(window) == .linked(""))
                #expect(group.isMember(window, of: workspace) && !window.minimized)
                stage.wait(.seconds(5))
                #expect(try stage.command() == .asked && group.isMember(window, of: workspace) && !window.minimized)
                stage.wait(.seconds(1))
                #expect(try stage.command() == .unlinked && !group.isMember(window, of: workspace) && window.minimized)
                stage.wait(.seconds(2))
                // Unlinked here before, but the user has brought it back.
                #expect(await stage.bring(window) == .linked(""))
                #expect(group.isMember(window, of: workspace))
                for other in stage.workspaces where other != workspace { #expect(!group.isMember(window, of: other)) }
            }
        }
    }

    @Test func linkingTakesLessThanASecond() async throws {
        let window = try prepared(), start = stage.now
        #expect(await stage.bring(window, late: .milliseconds(100)) == .linked(""))
        let time = stage.now - start
        #expect(time >= .milliseconds(600) && time <= .milliseconds(800))
    }

    @Test func passingThroughLinksNothing() async throws {
        let first = try prepared(), second = Window(2)
        stage.after(.milliseconds(400)) { [stage] in stage.front = second }
        // The second window of the same check is linked only once it has stayed itself.
        #expect(await stage.bring(first) == .linked(""))
        #expect(!stage.group.isTracked(first) && stage.group.isMember(second, of: stage.active))
    }

    @Test func aWindowThatLeavesTheFrontIsNotLinked() async throws {
        let window = try prepared()
        stage.after(.milliseconds(400)) { [stage] in stage.front = nil }
        #expect(await stage.bring(window) == .refused(.leftFront))
    }

    /// On its way out of the Dock a window still says that it is minimized, and slow apps say nothing at first.
    @Test func missingAnswersAreAskedForAgain() async throws {
        let window = try prepared()
        stage.silent = LinkCheck<Window>.misses - 1
        #expect(await stage.bring(window) == .linked(""))
        let other = Window(2)
        stage.failures = 3
        #expect(await stage.bring(other) == .linked(""))
        stage.silent = 100
        #expect(await stage.bring(Window(3)) == .refused(.noAnswer))
    }

    @Test func aWindowThatOnlyMacOSMovedForwardIsNotLinked() async throws {
        let window = try prepared()
        #expect(await stage.comesForward(window) == .refused(.noInput))
        #expect(!stage.group.isTracked(window))
        // The user puts one window away and macOS shows the next. The press is counted afterwards.
        stage.mark()
        stage.after(.milliseconds(300)) { [stage] in stage.presses += 1 }
        stage.wait(.milliseconds(100))
        #expect(await stage.comesForward(window) == .refused(.settling))
    }

    @Test func theWindowInFrontAfterASwitchIsNotAChoiceUntilItHasBeenPutAway() async throws {
        let window = Window(1)
        stage.front = window
        stage.standing.set(window, pid: 1)
        stage.wait(.seconds(1))
        #expect(await stage.bring(window) == .refused(.standing))
        window.minimized = true
        #expect(await stage.bring(window) == .linked(""))
    }

    @Test func aWindowFromTheDockCountsEvenRightAfterASwitch() async throws {
        let window = Window(1)
        window.minimized = true
        try stage.go(to: stage.workspaces[2])
        stage.wait(.milliseconds(200))
        #expect(await stage.bring(window, late: .milliseconds(200)) == .linked(""))
    }

    /// The user looks in the dial right after bringing a window forward.
    @Test func reprisesOwnDialOnlyDelaysTheLink() async throws {
        let window = try prepared()
        stage.after(.milliseconds(300)) { [stage] in stage.own = true }
        stage.after(.seconds(8)) { [stage] in (stage.own, stage.busy) = (false, true) }
        stage.after(.seconds(12)) { [stage] in stage.busy = false }
        #expect(await stage.bring(window) == .linked(""))
        stage.busy = true
        #expect(await stage.bring(Window(2)) == .refused(.busy))
    }

    @Test func aSwitchEndsTheCheck() async throws {
        let window = try prepared()
        stage.after(.milliseconds(400)) { [stage] in stage.active = stage.workspaces[2] }
        #expect(await stage.bring(window) == .refused(.workspaceChanged))
    }

    /// An app that is linked on one workspace is linked on the next as well, with another window or with the same.
    @Test func linksElsewhereDoNotMatter() async throws {
        let window = try prepared()
        #expect(await stage.bring(window) == .linked(""))
        #expect(await stage.bring(window) == .refused(.alreadyLinked))
        try stage.go(to: stage.workspaces[3])
        stage.wait(.seconds(1))
        #expect(window.minimized)
        #expect(await stage.bring(Window(1)) == .linked(""))
    }

    @Test func problemsThatPassAreTriedAgain() {
        for problem in [Desktop.Problem.noWindow, .notVisible, .changed] {
            #expect(Desktop.automaticOutcome(of: problem) == .retry(.noAnswer))
        }
        #expect(Desktop.automaticOutcome(of: Desktop.Problem.dedicated) == .refused(.otherDocument))
        #expect(Desktop.automaticOutcome(of: CancellationError()) == .refused(.failed))
    }

    // MARK: The second press

    @Test func onlyASecondPressOnTheSameWindowSoonAfterUnlinks() {
        var request = UnlinkRequest<Int>()
        let a = UUID(), b = UUID(), start = ContinuousClock.now
        func press(_ window: Int, _ workspace: UUID, _ time: Duration) -> Bool {
            request.confirm(window, in: workspace, now: start + time, same: ==)
        }
        let first = press(1, a, .zero), second = press(1, a, .milliseconds(2999)), third = press(1, a, .seconds(3))
        #expect(!first && second && !third)
        let late = press(1, a, .seconds(6)), other = press(2, a, .seconds(7)), back = press(1, a, .seconds(8))
        #expect(!late && !other && !back)
        let elsewhere = press(1, b, .seconds(9))
        #expect(!elsewhere)
        request.seen(1, same: ==)
        let kept = press(1, b, .seconds(10))
        #expect(kept)
        _ = press(1, b, .seconds(11))
        request.seen(2, same: ==)
        let between = press(1, b, .seconds(12))
        #expect(!between)
        request.activated()
        let app = press(1, b, .seconds(13))
        #expect(!app)
        #expect(Desktop.linkedAlready(app: "App", here: "Alfa")
            == "App är redan kopplat till Alfa. Tryck igen för att koppla loss.")
    }

    // MARK: A linked window is in view

    @Test func linkedWindowsOutOfViewAreFound() throws {
        let group = stage.group, here = stage.active
        let shown = Window(1), docked = Window(2), hidden = Window(3), pinned = Window(4), reserved = Window(5)
        for window in [shown, docked, hidden, pinned, reserved] { group.bind(window, to: here) }
        try group.setPinned(pinned, true, in: here)
        for window in [docked, pinned, reserved] { window.minimized = true }
        hidden.hidden = true
        let elsewhere = Window(6), silent = Window(7)
        group.bind(elsewhere, to: stage.workspaces[1])
        group.bind(silent, to: here)
        elsewhere.minimized = true
        let found = Desktop.outOfView(in: here, group: group, reserved: { $0 === reserved },
                                      concealed: { $0 === silent ? nil : $0.minimized || $0.hidden })
        #expect(found.count == 2 && found.contains { $0 === docked } && found.contains { $0 === hidden })
        // One that Reprise itself put in the Dock is not the user's doing.
        try stage.go(to: stage.workspaces[1])
        #expect(shown.minimized)
        #expect(Desktop.outOfView(in: here, group: group, reserved: { _ in false }, concealed: { $0.minimized })
            .allSatisfy { $0 !== shown })
    }

    @Test func whatHappensToThem() {
        typealias Service = MinimizedLinkService
        #expect(Service.fate(arriving: false, protected: false, unlinks: true) == .unlink)
        #expect(Service.fate(arriving: false, protected: false, unlinks: false) == .keep)
        #expect(Service.fate(arriving: false, protected: true, unlinks: true) == .show)
        #expect(Service.fate(arriving: false, protected: true, unlinks: false) == .show)
        #expect(Service.fate(arriving: true, protected: true, unlinks: true) == .later)
    }

    @Test func nothingIsDecidedWhileTheUserIsAway() {
        let service = MinimizedLinkService()
        #expect(!service.isSuspended)
        service.note(NSWorkspace.willSleepNotification)
        service.note(NSWorkspace.sessionDidResignActiveNotification)
        service.note(NSWorkspace.didWakeNotification)
        #expect(service.isSuspended)
        service.note(NSWorkspace.sessionDidBecomeActiveNotification)
        #expect(!service.isSuspended)
    }

    /// Command + H on a window that is also linked elsewhere must not leave a claim on the Dock.
    @Test func aHiddenWindowLeavesWithoutADockClaim() throws {
        let group = stage.group, visibility = WorkspaceVisibility<Window>()
        let (a, b, c) = (stage.workspaces[0], stage.workspaces[1], stage.workspaces[2])
        let window = Window(1)
        group.bind(window, to: a)
        try group.setShared(window, with: b, true, in: a)
        window.hidden = true
        #expect(try Desktop.unlinkMinimized(window, from: a, group: group, inDock: false) == nil)
        #expect(group.unowned(window) && group.isMember(window, of: b))
        // Reprise put this one in the Dock before the user hid the app. The switches must still work.
        let docked = Window(1)
        group.bind(docked, to: b)
        docked.minimized = true
        group.claimMinimized(docked)
        func go(_ from: UUID, _ to: UUID) throws {
            try visibility.transition(group: group, from: from, to: to) { excluded in
                try group.transitionBatched(to: to, excluding: excluded, read: { $0.minimized },
                                            begin: { window, hide in { window.minimized = hide } },
                                            write: { $0.minimized = $1 }, commit: {})
            }
        }
        try go(b, c)
        #expect(docked.minimized)
        try go(c, b)
        #expect(!docked.minimized)
    }

    /// Reprise put one window in the Dock, and then the user hid the app from another workspace.
    @Test func aDockedWindowOfAHiddenAppStillComesBack() throws {
        let group = stage.group, visibility = WorkspaceVisibility<Window>()
        let (here, there) = (stage.workspaces[0], stage.workspaces[1])
        let docked = Window(1), sibling = Window(1)
        group.bind(docked, to: there)
        group.bind(sibling, to: here)
        docked.minimized = true
        group.claimMinimized(docked)
        (docked.hidden, sibling.hidden) = (true, true)
        try visibility.transition(group: group, from: here, to: there) { excluded in
            try group.transitionBatched(to: there, excluding: excluded, read: { $0.minimized },
                                        begin: { window, hide in { window.minimized = hide } },
                                        write: { $0.minimized = $1 }, commit: {})
        }
        #expect(!docked.minimized && !sibling.minimized)
    }

    @Test func pinnedWindowsAndTheProjectsOwnBrowserAreNamedAsSuch() throws {
        let window = Window(1)
        stage.group.bind(window, to: stage.active)
        try stage.group.setPinned(window, true, in: stage.active)
        #expect(Desktop.automaticRefusal(of: window, in: stage.active, group: stage.group, reserved: false) == .pinned)
        #expect(Desktop.automaticRefusal(of: window, in: stage.active, group: stage.group, reserved: true) == .projectBrowser)
    }

    @Test func anAppWithoutAWindowIsAskedForOne() {
        #expect(MissingWindow.step(windows: 0, chosen: false) == .ask && MissingWindow.step(windows: 0, chosen: true) == .ask)
        #expect(MissingWindow.step(windows: 1, chosen: false) == .show && MissingWindow.step(windows: 3, chosen: true) == .show)
        // Only the user can say which one is meant.
        #expect(MissingWindow.step(windows: 2, chosen: false) == .leave)
        #expect(MissingWindow.step(windows: nil, chosen: true) == .leave)
        #expect(MissingWindow.failure("App", here: "Alfa")
            == "App visade inget fönster, så inget kopplades till Alfa. Öppna ett fönster i appen, så kopplas det.")
    }

    // MARK: The notice

    @Test func theNoticeStaysAtTheTopEdgeOfTheWindow() {
        let area = NSRect(x: 0, y: 0, width: 1400, height: 900), size = NSSize(width: 300, height: 36)
        #expect(StatusNotice.origin(for: size, at: NSRect(x: 200, y: 100, width: 600, height: 500), in: area)
            == NSPoint(x: 350, y: 606))
        // No room above, so it lies over the title bar.
        #expect(StatusNotice.origin(for: size, at: NSRect(x: 0, y: 0, width: 1400, height: 900), in: area)
            == NSPoint(x: 550, y: 862))
        #expect(StatusNotice.origin(for: size, at: NSRect(x: -500, y: 100, width: 600, height: 500), in: area).x == 0)
    }
}
