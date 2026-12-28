import AppKit
import RepriseCore
import Testing
@testable import RepriseMac

private enum Loss: CaseIterable, Sendable {
    case live, held

    /// A release leaves the decision to mouse-up. A lost context never does.
    var expected: DragActivation.Result { self == .live ? .cancel : .wait }
}

@MainActor
private final class Probe {
    var live = true
    var held = true
    var moves = true
    var focus: Bool? = true
    var lossWhileMoving: Loss?
    var lossWhileFocusing: Loss?
    private(set) var movingReads = 0
    private(set) var focusReads = 0

    func evaluate(verified: Bool = false, active: Bool = false, latched: Bool = false,
                  pending: Bool = false) -> DragActivation.Result {
        DragActivation.evaluate(
            verified: verified, active: active, latched: latched, pending: pending,
            live: { self.live },
            held: { self.held },
            moving: {
                self.movingReads += 1
                self.lose(self.lossWhileMoving)
                return self.moves
            },
            focused: {
                self.focusReads += 1
                self.lose(self.lossWhileFocusing)
                return self.focus
            })
    }

    private func lose(_ loss: Loss?) {
        switch loss {
        case .live: live = false
        case .held: held = false
        case nil: break
        }
    }
}

@MainActor
struct DragActivationTests {
    @Test(arguments: [false, true]) func inactiveHidesWithoutReads(verified: Bool) {
        let probe = Probe()
        #expect(probe.evaluate(verified: verified) == .hide)
        #expect(probe.movingReads == 0)
        #expect(probe.focusReads == 0)
    }

    @Test func directFlagsMustMatchExactly() {
        let probe = Probe()
        let extra = DragSafety.matches([.option, .command], modifier: .option)
        #expect(probe.evaluate(active: extra) == .hide)
        #expect(probe.movingReads == 0)
        let exact = DragSafety.matches(.option, modifier: .option)
        #expect(probe.evaluate(active: exact) == .show)
        #expect(probe.movingReads == 1)
        #expect(probe.focusReads == 1)
    }

    @Test func verifiedActiveOrLatchedShowsWithoutReads() {
        let probe = Probe()
        #expect(probe.evaluate(verified: true, active: true) == .show)
        #expect(probe.evaluate(verified: true, latched: true) == .show)
        #expect(probe.movingReads == 0)
        #expect(probe.focusReads == 0)
    }

    @Test func pendingRetriesAfterKeysAreReleased() {
        let probe = Probe()
        probe.moves = false
        #expect(probe.evaluate(active: true, pending: true) == .wait)
        #expect(probe.evaluate(pending: true) == .wait)
        #expect(probe.movingReads == 2)
        #expect(probe.focusReads == 0)
        probe.moves = true
        #expect(probe.evaluate(pending: true) == .show)
        #expect(probe.movingReads == 3)
        #expect(probe.focusReads == 1)
    }

    @Test(arguments: [false, true]) func verifiedPendingRechecksOnlyFocus(focus: Bool) {
        let probe = Probe()
        probe.focus = focus
        #expect(probe.evaluate(verified: true, pending: true) == (focus ? .show : .cancel))
        #expect(probe.movingReads == 0)
        #expect(probe.focusReads == 1)
    }

    @Test func anUnconfirmedWindowWaitsAndIsAskedAgain() {
        let probe = Probe()
        probe.focus = nil
        #expect(probe.evaluate(active: true) == .wait)
        #expect(probe.evaluate(active: true) == .wait)
        probe.focus = true
        #expect(probe.evaluate(active: true) == .show)
        #expect(probe.focusReads == 3)
    }

    @Test func nothingIsShownBeforeTheWindowMoves() {
        let probe = Probe()
        probe.moves = false
        #expect(probe.evaluate(active: true) == .wait)
        #expect(probe.focusReads == 0)
    }

    @Test func lostFocusCancelsUnverifiedDrag() {
        let probe = Probe()
        probe.focus = false
        #expect(probe.evaluate(active: true) == .cancel)
        #expect(probe.focusReads == 1)
    }

    @Test(arguments: Loss.allCases) private func lossBeforeReads(_ loss: Loss) {
        for verified in [false, true] {
            let probe = Probe()
            probe.live = loss != .live
            probe.held = loss != .held
            #expect(probe.evaluate(verified: verified, active: true) == loss.expected)
            #expect(probe.evaluate(verified: verified, pending: true) == loss.expected)
            #expect(probe.movingReads == 0)
            #expect(probe.focusReads == 0)
        }
    }

    @Test(arguments: Loss.allCases) private func lossWhileMoving(_ loss: Loss) {
        for moves in [false, true] {
            let probe = Probe()
            probe.moves = moves
            probe.lossWhileMoving = loss
            #expect(probe.evaluate(pending: true) == loss.expected)
            #expect(probe.movingReads == 1)
            #expect(probe.focusReads == 0)
        }
    }

    @Test(arguments: Loss.allCases) private func lossWhileFocusing(_ loss: Loss) {
        for verified in [false, true] {
            let probe = Probe()
            probe.lossWhileFocusing = loss
            #expect(probe.evaluate(verified: verified, pending: true) == loss.expected)
            #expect(probe.movingReads == (verified ? 0 : 1))
            #expect(probe.focusReads == 1)
        }
    }
}
