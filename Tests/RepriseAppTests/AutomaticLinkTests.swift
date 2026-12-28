import AppKit
import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

/// When a window that comes forward may be linked. No real input or window is read.
@MainActor
struct AutomaticLinkTests {
    private func input(_ presses: UInt32, _ seconds: Double = 0) -> InputCount {
        InputCount(presses: presses, secondsSince: seconds)
    }

    private func accepts(_ gate: inout AutomaticLinkGate, _ input: InputCount, from pid: pid_t = 1,
                         activated: Bool = true, launching: Bool = false) -> Bool {
        gate.accepts(pid: pid, activated: activated, launching: launching, input: input)
    }

    @Test func onlyNewInputAfterRepriseCounts() {
        var gate = AutomaticLinkGate()
        gate.mark(input(5))
        // The switch raised a window. The click that chose the workspace is older.
        #expect(!accepts(&gate, input(5)))
        #expect(!accepts(&gate, input(5), activated: false))
        #expect(accepts(&gate, input(6)))
        // Another window in the same app.
        #expect(accepts(&gate, input(6), activated: false))
    }

    @Test func anAppThatShowsItselfIsIgnored() {
        var gate = AutomaticLinkGate()
        gate.mark(input(1))
        #expect(accepts(&gate, input(2, AutomaticLinkGate.recent)))
        #expect(!accepts(&gate, input(2, AutomaticLinkGate.recent + 1)))
        // A slow launch still belongs to the click that started it.
        #expect(accepts(&gate, input(2, AutomaticLinkGate.recent + 1), launching: true))
        #expect(!accepts(&gate, input(2, AutomaticLinkGate.launching + 1), launching: true))
    }

    @Test func closingADialogOnlyReturnsToTheAppBehindIt() {
        var gate = AutomaticLinkGate()
        #expect(accepts(&gate, input(1), from: 1))
        gate.ownActivation()
        #expect(!accepts(&gate, input(2), from: 1))
        #expect(accepts(&gate, input(3), from: 1))
        gate.ownActivation()
        #expect(accepts(&gate, input(4), from: 2))
        // After a switch, the same app is a new choice.
        gate.ownActivation()
        gate.mark(input(5))
        #expect(accepts(&gate, input(6), from: 2))
    }

    @Test func theSettingIsOnUntilTurnedOff() throws {
        let name = "test.reprise.automatic." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let service = AutomaticLinkService(defaults: defaults)
        #expect(service.enabled)
        service.setEnabled(false)
        #expect(!AutomaticLinkService(defaults: defaults).enabled)
        service.setEnabled(true)
        #expect(AutomaticLinkService(defaults: defaults).enabled)
    }

    @Test func aNewFocusChangeReplacesTheCheckInProgress() async {
        let service = AutomaticLinkService()
        var finished: [Int] = []
        for index in 0..<2 {
            service.start {
                guard (try? await Task.sleep(for: .milliseconds(5))) != nil else { return }
                finished.append(index)
            }
        }
        await service.waitForCurrent()
        #expect(finished == [1])
        var cancelled = false
        service.start { cancelled = Task.isCancelled }
        let pending = Task { await service.waitForCurrent() }
        service.cancel()
        await pending.value
        await Task.yield()
        #expect(cancelled)
    }
}

/// Which window counts as brought forward after a switch.
@MainActor
struct StandingWindowTests {
    private func input(_ presses: UInt32) -> InputCount { InputCount(presses: presses, secondsSince: 0) }
    private func passes(_ standing: inout StandingWindow<Int>, _ window: Int) -> Bool {
        standing.isPassed(by: window, same: ==)
    }
    private func accepts(_ gate: inout AutomaticLinkGate, at now: ContinuousClock.Instant = .now) -> Bool {
        gate.accepts(pid: 1, activated: true, launching: false, input: input(2), now: now)
    }

    /// Repeated keys and early typing raise the count before the switch's own focus change arrives.
    @Test func focusThatMovesRightAfterASwitchIsNotTheUsers() {
        var gate = AutomaticLinkGate()
        let start = ContinuousClock.now
        gate.mark(input(1))
        gate.switched(now: start)
        for early in [Duration.zero, .milliseconds(499)] {
            #expect(!accepts(&gate, at: start + early))
        }
        #expect(accepts(&gate, at: start + AutomaticLinkGate.settling))
    }

    @Test func theWindowInFrontCountsOnlyAfterAnotherOne() {
        var standing = StandingWindow<Int>()
        #expect(passes(&standing, 1))
        standing.set(1, pid: 10)
        #expect(!passes(&standing, 1))
        #expect(!passes(&standing, 1))
        standing.activated(10)
        #expect(!passes(&standing, 1))
        #expect(passes(&standing, 2))
        #expect(passes(&standing, 1))
        standing.set(1, pid: 10)
        standing.activated(20)
        #expect(passes(&standing, 1))
    }

    /// The app shows itself on another workspace after keys have been pressed there.
    @Test func anAppThatRepriseOpenedMayNotLinkItself() {
        var reopened = ReopenedApps()
        let start = ContinuousClock.now
        reopened.opened(1)
        reopened.activated(1)
        #expect(reopened.holds(1, now: start + .seconds(60)) && !reopened.holds(2, now: start))
        reopened.finished(1, linked: true, now: start)
        reopened.activated(1)
        #expect(reopened.holds(1, now: start + .seconds(9)))
        // Going to another app and back is a choice.
        reopened.activated(2)
        reopened.activated(1)
        #expect(!reopened.holds(1, now: start))
        // An app that stayed in the background does not wait for that.
        reopened.opened(3)
        reopened.finished(3, linked: true, now: start)
        reopened.activated(2)
        #expect(reopened.holds(3, now: start) && !reopened.holds(3, now: start + ReopenedApps.grace))
        // Without a linked window, only leaving the app counts.
        reopened.opened(4)
        reopened.finished(4, linked: false, now: start)
        #expect(reopened.holds(4, now: start + .seconds(600)))
    }

    @Test func theServiceNotesTheWindowOnceFocusHasSettled() async {
        let service = AutomaticLinkService()
        var looks = 0
        service.switched { looks += 1; return nil }
        #expect(!accepts(&service.gate))
        // A new switch replaces the look, and nothing is read before focus has settled.
        service.switched { looks += 10; return nil }
        #expect(looks == 0)
        await service.waitForLook()
        #expect(looks == 10)
        service.switched { looks += 100; return nil }
        service.stop()
        await service.waitForLook()
        #expect(looks == 10)
    }
}
