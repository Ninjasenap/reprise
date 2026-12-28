import Testing
@testable import RepriseMac

private enum HintLoss: CaseIterable, Sendable {
    case live, held
    var expected: DragActivation.Result { self == .live ? .cancel : .wait }
}

@MainActor
private final class HintProbe {
    enum Read { case moving, hint, focus }
    var live = true
    var held = true
    var moves = false
    var hints = true
    var focus = true
    var loss: (during: Read, kind: HintLoss)?
    private(set) var reads: [Read] = []

    func evaluate(verified: Bool = false, active: Bool = true, latched: Bool = false,
                  pending: Bool = false) -> DragActivation.Result {
        DragActivation.evaluate(
            verified: verified, active: active, latched: latched, pending: pending,
            live: { self.live }, held: { self.held },
            moving: { self.read(.moving, self.moves) },
            focused: { self.read(.focus, self.focus) },
            hint: { self.read(.hint, self.hints) })
    }

    func lose(_ kind: HintLoss) {
        if kind == .live { live = false } else { held = false }
    }

    private func read(_ read: Read, _ value: Bool) -> Bool {
        reads.append(read)
        if let loss, loss.during == read { lose(loss.kind) }
        return value
    }
}

@MainActor
struct DragActivationHintTests {
    @Test func directModifierHintsAfterFreshFocus() {
        let probe = HintProbe()
        #expect(probe.evaluate() == .hint)
        #expect(probe.reads == [.moving, .hint, .focus])
    }

    @Test func missingHintWaitsWithoutFocusRead() {
        let probe = HintProbe()
        probe.hints = false
        #expect(probe.evaluate() == .wait)
        #expect(probe.reads == [.moving, .hint])
    }

    @Test func shortcutsNeverReadHint() {
        for active in [false, true] {
            let probe = HintProbe()
            #expect(probe.evaluate(active: active, latched: true) == .wait)
            #expect(probe.evaluate(active: active, pending: true) == .wait)
            #expect(probe.reads == [.moving, .moving])
        }
    }

    @Test func otherPathsNeverReadHint() {
        let probe = HintProbe()
        #expect(probe.evaluate(active: false) == .hide)
        #expect(probe.evaluate(verified: true) == .show)
        #expect(probe.evaluate(verified: true, pending: true) == .show)
        probe.moves = true
        #expect(probe.evaluate() == .show)
        #expect(probe.reads == [.focus, .moving, .focus])
    }

    @Test(arguments: [false, true]) func lostFocusCancelsHint(released: Bool) {
        let probe = HintProbe()
        probe.focus = false
        if released { probe.loss = (.focus, .held) }
        #expect(probe.evaluate() == .cancel)
        #expect(probe.reads == [.moving, .hint, .focus])
    }

    @Test(arguments: HintLoss.allCases) private func interruptionStopsHint(_ kind: HintLoss) {
        let early = HintProbe()
        early.lose(kind)
        #expect(early.evaluate() == kind.expected)
        #expect(early.reads.isEmpty)
        let moving = HintProbe()
        moving.loss = (.moving, kind)
        #expect(moving.evaluate() == kind.expected)
        #expect(moving.reads == [.moving])
        let focusing = HintProbe()
        focusing.loss = (.focus, kind)
        #expect(focusing.evaluate() == kind.expected)
        #expect(focusing.reads == [.moving, .hint, .focus])
    }
}
