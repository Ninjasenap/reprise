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

    private let start = ContinuousClock.now

    /// The window comes forward and is judged at the same moment.
    private func verdict(_ gate: AutomaticLinkGate, _ input: InputCount, after: Duration, waited: Duration = .zero,
                         launching: Bool = false, broughtBack: Bool = false) -> LinkVerdict {
        gate.verdict(event: start + after, launching: launching, broughtBack: broughtBack, input: input,
                     now: start + after + waited)
    }

    @Test func onlyNewInputAfterRepriseCounts() {
        var gate = AutomaticLinkGate()
        gate.mark(input(5), now: start)
        // The switch raised a window. The click that chose the workspace is older.
        #expect(verdict(gate, input(5), after: .seconds(1), waited: .seconds(1)) == .refuse(.noInput))
        #expect(verdict(gate, input(6), after: .seconds(1)) == .accept)
    }

    /// macOS counts a click 70 to 430 ms late, so the window is often in front first. This used to lose the first
    /// window after every switch.
    @Test func aClickThatIsCountedLateIsWaitedFor() {
        var gate = AutomaticLinkGate()
        gate.mark(input(5), now: start)
        #expect(verdict(gate, input(5), after: .seconds(3), waited: .milliseconds(430)) == .wait)
        #expect(verdict(gate, input(6), after: .seconds(3), waited: .milliseconds(431)) == .accept)
        #expect(verdict(gate, input(5), after: .seconds(3), waited: .milliseconds(500)) == .refuse(.noInput))
    }

    @Test func focusThatFollowsWhatRepriseDidIsNotTheUsers() {
        var gate = AutomaticLinkGate()
        #expect(!gate.isSettling(now: start))
        gate.mark(input(5), now: start)
        #expect(gate.isSettling(now: start + .milliseconds(499)) && !gate.isSettling(now: start + .milliseconds(500)))
        // The command's own press is counted afterwards.
        #expect(verdict(gate, input(6), after: .milliseconds(499), waited: .seconds(1)) == .refuse(.settling))
        #expect(verdict(gate, input(6), after: .milliseconds(500)) == .accept)
        // macOS never takes a window out of the Dock by itself.
        #expect(verdict(gate, input(6), after: .milliseconds(100), broughtBack: true) == .accept)
        #expect(verdict(gate, input(5), after: .milliseconds(100), waited: .seconds(1), broughtBack: true) == .refuse(.noInput))
        gate.settle(input(6))
        #expect(verdict(gate, input(6), after: .seconds(1), waited: .seconds(1)) == .refuse(.noInput))
    }

    @Test func anAppThatShowsItselfIsIgnored() {
        var gate = AutomaticLinkGate()
        gate.mark(input(1), now: start)
        let recent = AutomaticLinkGate.recent, launching = AutomaticLinkGate.launching
        #expect(verdict(gate, input(2, recent), after: .seconds(9)) == .accept)
        #expect(verdict(gate, input(2, recent + 1), after: .seconds(9)) == .refuse(.oldInput))
        // A slow launch still belongs to the click that started it.
        #expect(verdict(gate, input(2, recent + 1), after: .seconds(9), launching: true) == .accept)
        #expect(verdict(gate, input(2, launching + 1), after: .seconds(9), launching: true) == .refuse(.oldInput))
    }

    @Test func aPauseCountsItsOwnPressOnceItHasArrived() async {
        let service = AutomaticLinkService()
        @MainActor final class Counter { var presses: UInt32 = 1 }
        let counter = Counter()
        service.pause { InputCount(presses: counter.presses, secondsSince: 0) }
        counter.presses = 2
        await service.waitForSettling()
        let later = ContinuousClock.now + .seconds(1)
        #expect(service.gate.verdict(event: later, launching: false, input: input(2), now: later + .seconds(1)) == .refuse(.noInput))
        #expect(service.gate.verdict(event: later, launching: false, input: input(3), now: later) == .accept)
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

    /// Some apps report one change several times. Starting over each time could go on for ever.
    @Test func reportsFromTheSameAppDoNotStartOver() async {
        let service = AutomaticLinkService()
        var runs: [Int] = []
        func follow(_ pid: pid_t, _ index: Int, broughtBack: Bool = false) {
            service.follow(pid, broughtBack: broughtBack) {
                guard (try? await Task.sleep(for: .milliseconds(5))) != nil else { return .refused(.interrupted) }
                runs.append(index)
                return .linked("")
            }
        }
        follow(1, 0)
        follow(1, 1, broughtBack: true)
        #expect(service.broughtBack && service.checking == 1)
        await service.waitForCurrent()
        #expect(runs == [0] && service.checking == nil)
        // Another app takes over, and the first one is noted as passed through.
        follow(1, 2)
        follow(2, 3)
        #expect(!service.broughtBack)
        await service.waitForCurrent()
        #expect(runs == [0, 3])
        #expect(service.log.entries.map(\.code) == [nil, .leftFront, nil])
        follow(1, 4)
        service.pause { InputCount(presses: 0, secondsSince: 0) }
        #expect(service.checking == nil && service.log.entries.last?.code == .interrupted)
        // Nothing was in progress, so there is nothing to note.
        service.pause { InputCount(presses: 0, secondsSince: 0) }
        #expect(service.log.entries.count == 4)
    }

    @Test func theLogHoldsOnlyCodesTimesAndPositions() {
        var log = LinkLog()
        #expect(log.report == "Inget fönster har prövats sedan Reprise startade.")
        log.add(nil, workspace: 0)
        log.add(.noInput, workspace: 1)
        log.add(.standing, workspace: 1)
        log.add(.noInput, workspace: 0)
        #expect(log.report.components(separatedBy: "\n") == [
            "Kopplade: 1 (arbetsyta 1: 1)",
            LinkRefusalCode.noInput.text + ": 2 (arbetsyta 1: 1, arbetsyta 2: 1)",
            LinkRefusalCode.standing.text + ": 1 (arbetsyta 2: 1)"
        ])
        for _ in 0..<LinkLog.limit { log.add(.busy, workspace: 0) }
        #expect(log.entries.count == LinkLog.limit && log.entries.allSatisfy { $0.code == .busy })
        #expect(Set(LinkRefusalCode.allCases.map(\.text)).count == LinkRefusalCode.allCases.count)
    }
}

/// Which window counts as brought forward after a switch.
@MainActor
struct StandingWindowTests {
    private func passes(_ standing: inout StandingWindow<Int>, _ window: Int) -> Bool {
        standing.isPassed(by: window, same: ==)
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
        service.switched({ looks += 1; return nil })
        // A new switch replaces the look, and nothing is read before focus has settled.
        service.switched({ looks += 10; return nil })
        #expect(looks == 0)
        await service.waitForLook()
        #expect(looks == 10)
        service.switched({ looks += 100; return nil })
        service.stop()
        await service.waitForLook()
        #expect(looks == 10)
    }
}
