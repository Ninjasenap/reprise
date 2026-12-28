import Testing
@testable import RepriseApp

@MainActor
struct SwitchFocusTests {
    private struct Failure: Error {}

    private static let fullLog = [
        "check", "read 0", "check", "check", "read 1", "check",
        "check", "focus 1", "check", "check", "confirm 1", "check",
    ]

    /// A nil state makes the minimized read throw. Only the numbered check reports an interruption.
    private func run(
        _ states: [Bool?],
        interruptedCheck: Int? = nil,
        focusFails: Bool = false,
        confirms: Bool = true
    ) -> (result: Bool, log: [String]) {
        var log: [String] = []
        var checks = 0
        let result = SwitchFocus.restore(
            Array(states.indices),
            uninterrupted: {
                log.append("check")
                checks += 1
                return checks != interruptedCheck
            },
            minimized: { window in
                log.append("read \(window)")
                guard let state = states[window] else { throw Failure() }
                return state
            },
            focus: { window in
                log.append("focus \(window)")
                if focusFails { throw Failure() }
            },
            confirmed: { window in
                log.append("confirm \(window)")
                return confirms
            }
        )
        return (result, log)
    }

    @Test func emptyListSucceedsWithoutOperations() {
        let outcome = run([])
        #expect(outcome.result)
        #expect(outcome.log.isEmpty)
    }

    @Test func allMinimizedSucceedsWithoutFocus() {
        let outcome = run([true, true])
        #expect(outcome.result)
        #expect(outcome.log == Array(Self.fullLog.prefix(6)))
    }

    @Test func focusesAndConfirmsOnlyTheFirstVisibleWindow() {
        let outcome = run([true, false, false])
        #expect(outcome.result)
        #expect(outcome.log == Self.fullLog)
    }

    @Test(arguments: 1...8)
    func interruptionStopsAtThatCheck(check: Int) {
        let outcome = run([true, false, false], interruptedCheck: check)
        #expect(!outcome.result)
        let boundaries = Self.fullLog.indices.filter { Self.fullLog[$0] == "check" }
        #expect(outcome.log == Array(Self.fullLog[...boundaries[check - 1]]))
    }

    @Test func readFailureStopsBeforeLaterWindows() {
        let outcome = run([true, nil, false])
        #expect(!outcome.result)
        #expect(outcome.log == Array(Self.fullLog.prefix(6)))
    }

    @Test func focusFailureNeverFallsBack() {
        let outcome = run([true, false, false], focusFails: true)
        #expect(!outcome.result)
        #expect(outcome.log == Array(Self.fullLog.prefix(9)))
    }

    @Test(arguments: [nil, 8] as [Int?])
    func falseConfirmationIsCheckedAndNeverRetried(interruptedCheck: Int?) {
        let outcome = run([true, false, false], interruptedCheck: interruptedCheck, confirms: false)
        #expect(!outcome.result)
        #expect(outcome.log == Self.fullLog)
    }
}
