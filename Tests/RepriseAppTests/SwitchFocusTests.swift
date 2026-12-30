import Foundation
import RepriseMac
import Testing
@testable import RepriseApp

@MainActor
struct SwitchFocusTests {
    private struct Failure: Error {}

    private static let fullLog = [
        "check", "read 0", "check", "check", "read 1",
        "focus 1", "check", "check", "confirm 1", "check",
    ]

    /// A nil state makes the minimized read throw. Only the numbered check reports an interruption.
    /// `readings` are what the app answers, the last one for every later read. `rereads` is how many times the
    /// bound allows another read.
    private func outcome(
        _ states: [Bool?],
        interruptedCheck: Int? = nil,
        focusFails: Bool = false,
        readings: [SwitchReading] = [.confirmed],
        rereads: Int = 0
    ) -> (focus: SwitchOutcome.Focus, log: [String]) {
        var log: [String] = []
        var checks = 0
        var read = 0
        var allowed = rereads
        let focus = SwitchFocus.restore(
            Array(states.indices),
            uninterrupted: {
                log.append("check")
                checks += 1
                return checks != interruptedCheck
            },
            attempt: { window in
                log.append("read \(window)")
                guard let state = states[window] else { throw Failure() }
                if state { return .minimized }
                log.append("focus \(window)")
                if focusFails { throw Failure() }
                return .activated
            },
            confirmed: { window in
                log.append("confirm \(window)")
                defer { read += 1 }
                return readings[min(read, readings.count - 1)]
            },
            again: {
                log.append("wait")
                allowed -= 1
                return allowed >= 0
            }
        )
        return (focus, log)
    }

    private func run(
        _ states: [Bool?],
        interruptedCheck: Int? = nil,
        focusFails: Bool = false,
        confirms: Bool = true
    ) -> (result: Bool, log: [String]) {
        let outcome = outcome(states, interruptedCheck: interruptedCheck, focusFails: focusFails,
                              readings: [confirms ? .confirmed : .unavailable])
        return (outcome.focus.settled, outcome.log)
    }

    @Test func emptyListSucceedsWithoutOperations() {
        let outcome = run([])
        #expect(outcome.result)
        #expect(outcome.log.isEmpty)
    }

    @Test func allMinimizedSucceedsWithoutFocus() {
        let outcome = run([true, true])
        #expect(outcome.result)
        #expect(outcome.log == ["check", "read 0", "check", "check", "read 1", "check"])
    }

    @Test func focusesAndConfirmsOnlyTheFirstVisibleWindow() {
        let outcome = run([true, false, false])
        #expect(outcome.result)
        #expect(outcome.log == Self.fullLog)
    }

    @Test(arguments: 1...6)
    func interruptionStopsAtThatCheck(check: Int) {
        let outcome = run([true, false, false], interruptedCheck: check)
        #expect(!outcome.result)
        let boundaries = Self.fullLog.indices.filter { Self.fullLog[$0] == "check" }
        #expect(outcome.log == Array(Self.fullLog[...boundaries[check - 1]]))
    }

    @Test func readFailureStopsBeforeLaterWindows() {
        let outcome = run([true, nil, false])
        #expect(!outcome.result)
        #expect(outcome.log == ["check", "read 0", "check", "check", "read 1", "check"])
    }

    @Test func focusFailureNeverFallsBack() {
        let outcome = run([true, false, false], focusFails: true)
        #expect(!outcome.result)
        #expect(outcome.log == Array(Self.fullLog.prefix(7)))
    }

    @Test(arguments: [nil, 6] as [Int?])
    func unansweredConfirmationIsCheckedAndNeverRetried(interruptedCheck: Int?) {
        let outcome = run([true, false, false], interruptedCheck: interruptedCheck, confirms: false)
        #expect(!outcome.result)
        #expect(outcome.log == Self.fullLog)
    }

    // MARK: - What the switch reports

    @Test func outcomesNameTheBranch() {
        #expect(outcome([]).focus == .nothingToFocus)
        #expect(outcome([true, true]).focus == .nothingToFocus)
        #expect(outcome([true, false]).focus == .confirmed(reads: 1))
        #expect(outcome([true, nil]).focus == .refused)
        #expect(outcome([false], focusFails: true).focus == .refused)
        #expect(outcome([false], readings: [.unavailable], rereads: 5).focus == .unconfirmed(reads: 1, answered: false))
        #expect(outcome([false], interruptedCheck: 1).focus == .interrupted)
        #expect(outcome([false], interruptedCheck: 2).focus == .interrupted)
        #expect(outcome([false], interruptedCheck: 3).focus == .interrupted)
        #expect(outcome([false], interruptedCheck: 4).focus == .interrupted)
    }

    /// The live fault. An activation is only a request, so the first read can come before the app is frontmost.
    @Test func anAppThatAnswersLateIsReadAgainAndActivatedOnce() {
        let outcome = outcome([false], readings: [.pending, .pending, .confirmed], rereads: 10)
        #expect(outcome.focus == .confirmed(reads: 3))
        #expect(outcome.log == [
            "check", "read 0", "focus 0", "check",
            "check", "confirm 0", "check", "wait",
            "check", "confirm 0", "check", "wait",
            "check", "confirm 0", "check",
        ])
        #expect(outcome.log.filter { $0.hasPrefix("focus") }.count == 1)
    }

    @Test func theBoundEndsTheWait() {
        let outcome = outcome([false], readings: [.pending], rereads: 2)
        #expect(outcome.focus == .unconfirmed(reads: 3, answered: true))
        #expect(outcome.log.filter { $0 == "confirm 0" }.count == 3)
        #expect(outcome.log.filter { $0 == "wait" }.count == 3)
        #expect(outcome.log.filter { $0.hasPrefix("focus") }.count == 1)
    }

    @Test func withoutABoundNothingIsReadTwice() {
        let outcome = outcome([false], readings: [.pending])
        #expect(outcome.focus == .unconfirmed(reads: 1, answered: true))
    }

    /// A read without an answer can itself have taken the app's whole timeout.
    @Test func aReadWithoutAnAnswerEndsTheWaitAtOnce() {
        let outcome = outcome([false], readings: [.pending, .unavailable, .confirmed], rereads: 10)
        #expect(outcome.focus == .unconfirmed(reads: 2, answered: false))
        #expect(outcome.log.filter { $0 == "wait" }.count == 1)
    }

    /// Checks 3 and 4 surround the first read, 5 and 6 the second.
    @Test(arguments: [5, 6])
    func newInputDuringTheWaitStopsIt(check: Int) {
        let outcome = outcome([false], interruptedCheck: check, readings: [.pending, .pending, .confirmed], rereads: 10)
        #expect(outcome.focus == .interrupted)
        #expect(outcome.log.filter { $0 == "confirm 0" }.count == (check == 5 ? 1 : 2))
        #expect(outcome.log.last == "check")
    }

    /// The time runs from the first read without a confirmation, not from when the window was asked to come forward.
    @Test func theRealBoundIsShortAndStopsByItself() {
        let again = SwitchFocus.bounded(by: .milliseconds(30))
        Thread.sleep(forTimeInterval: 0.05)
        let start = ContinuousClock.now
        var turns = 0
        while again() { turns += 1 }
        let spent = ContinuousClock.now - start
        #expect(turns >= 1)
        #expect(spent >= .milliseconds(30) && spent < .milliseconds(500))
        #expect(SwitchFocus.patience <= .milliseconds(250))
    }
}
