import Foundation
import RepriseCore
import Testing

@MainActor
struct WindowGroupDisplayTests {
    private final class Token {}
    enum Stage: CaseIterable { case lookup, frame, verify, fallback }

    private let group = WindowGroup<Token>()
    private let workspace = UUID()
    private let first = Token()
    private let second = Token()

    init() {
        group.bind(second, to: workspace)
        group.bind(first, to: workspace)
    }

    @Test(arguments: [7, nil] as [Int?])
    func promotesFromOneLookupEvenWithAnUnreadableFrame(found: Int?) throws {
        try group.setPinned(second, true, in: workspace)
        var calls: [Stage] = []
        let result = group.focusedDisplay(in: workspace, candidate: {
            calls.append(.lookup)
            return second
        }, display: { window in
            calls.append(.frame)
            #expect(window === second)
            return found
        }, verified: { window in
            calls.append(.verify)
            #expect(window === second)
            return true
        }, fallback: {
            calls.append(.fallback)
            return 1
        })
        #expect(result == (found ?? 1))
        let expected: [Stage] = found == nil ? [.lookup, .frame, .fallback, .verify] : [.lookup, .frame, .verify]
        #expect(calls == expected)
        #expect(group.all.first === second)
        #expect(group.isPinned(second))
    }

    @Test func failedLookupFallsBackWithoutRetry() {
        var calls: [Stage] = []
        let result = group.focusedDisplay(in: workspace, candidate: {
            calls.append(.lookup)
            return nil
        }, display: { _ in
            calls.append(.frame)
            return 7
        }, verified: { _ in
            calls.append(.verify)
            return true
        }, fallback: {
            calls.append(.fallback)
            return 1
        })
        #expect(result == 1)
        #expect(calls == [.lookup, .fallback])
        #expect(group.all.first === first)
    }

    @Test func noDisplayHasNoFocusEffect() {
        let result: Int? = group.focusedDisplay(
            in: workspace, candidate: { second }, display: { _ in nil },
            verified: { _ in true }, fallback: { nil })
        #expect(result == nil)
        #expect(group.all.first === first)
    }

    @Test(arguments: [Stage.frame, .fallback])
    func changingVisitInvalidatesTheCandidate(stage: Stage) {
        let original = UUID()
        var visit = original
        let result = group.focusedDisplay(in: workspace, candidate: { second }, display: { _ in
            if stage == .frame { visit = UUID() }
            return stage == .frame ? 7 : nil
        }, verified: { _ in visit == original }, fallback: {
            if stage == .fallback { visit = UUID() }
            return 1
        })
        #expect(result == 1)
        #expect(group.all.first === first)
    }

    @Test func foreignOrUnlinkedWindowDeterminesDisplayWithoutPromotion() throws {
        let foreign = Token()
        try group.recover(foreign, in: UUID(), pin: true)
        let previous = group.all
        for window in [foreign, Token()] {
            let result = group.focusedDisplay(in: workspace, candidate: { window },
                display: { _ in 7 }, verified: { _ in true }, fallback: { 1 })
            #expect(result == 7)
            let unchanged = group.all.elementsEqual(previous, by: ===)
            #expect(unchanged)
        }
    }

    @Test(arguments: Stage.allCases)
    func reentryKeepsDisplayButDiscardsPromotion(stage: Stage) {
        func reenter(_ current: Stage) {
            guard current == stage else { return }
            group.detach(second)
            #expect(throws: Never.self) { try group.recover(second, in: workspace, pin: false) }
        }
        let result: Int? = group.focusedDisplay(in: workspace, candidate: {
            reenter(.lookup)
            return second
        }, display: { _ in
            reenter(.frame)
            return nil
        }, verified: { _ in
            reenter(.verify)
            return true
        }, fallback: {
            reenter(.fallback)
            return 1
        })
        #expect(result == 1)
        #expect(group.all.first === first)
    }

    @Test func nextEventAndSwitchEachRequireFreshFocus() {
        var lookups = 0
        for window in [second, first] {
            _ = group.focusedDisplay(in: workspace, candidate: {
                lookups += 1
                return window
            }, display: { _ in 7 }, verified: { _ in true }, fallback: { nil })
            #expect(group.all.first === window)
        }
        group.rememberFocus(in: workspace, belongs: { _ in true }) {
            lookups += 1
            return second
        }
        #expect(lookups == 3)
        #expect(group.all.first === second)
    }
}
