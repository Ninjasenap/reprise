import Foundation
import RepriseMac
import Testing
@testable import RepriseApp

/// Synthetic looks only. No process, window or clock is waited for.
@MainActor
struct RestorePaceTests {
    private final class Window {}

    @MainActor
    private final class Probe { var looks = 0 }

    /// Runs the real settling loop without sleeping and counts the looks.
    private func settle(launching: @escaping @MainActor (Int) -> Bool = { _ in false },
                        concealed: @escaping @MainActor (Int) -> Bool = { _ in false },
                        sight: @escaping @MainActor (Int) -> SoleWindow<Window>) async -> (window: Window?, looks: Int) {
        let pace = RestorePace()
        let probe = Probe()
        let window: Window? = await ResumeBinding.settle(valid: { true }, look: { () -> SoleWindow<Window> in
            probe.looks += 1
            let look = probe.looks
            let hidden = concealed(look)
            return pace.check(sight(look), launching: launching(look), concealed: { hidden })
        }, same: { $0 === $1 }, pause: {})
        return (window, probe.looks)
    }

    @Test func aConcealedAppEndsAtTheFirstLookEvenWhileStarting() async {
        let result = await settle(launching: { _ in true }, concealed: { _ in true }, sight: { _ in .waiting })
        #expect(result.window == nil && result.looks == 1)
    }

    @Test func anAppMinimizedDuringTheWaitEndsIt() async {
        let result = await settle(launching: { _ in true }, concealed: { $0 == 4 }, sight: { _ in .waiting })
        #expect(result.window == nil && result.looks == 4)
    }

    @Test func aRunningAppWithoutAWindowGetsAFewLooks() async {
        let result = await settle(sight: { _ in .waiting })
        #expect(result.window == nil && result.looks == RestorePace.patience)
    }

    @Test func oneInconclusiveLookDoesNotLoseAReadyWindow() async {
        let window = Window()
        let result = await settle(sight: { $0 == 1 ? .waiting : .ready(window) })
        #expect(result.window === window && result.looks == 1 + ResumeBinding.required)
    }

    @Test func aStartingAppKeepsTheLongerBoundedWait() async {
        let window = Window()
        let late = await settle(launching: { _ in true }, sight: { $0 <= 10 ? .waiting : .ready(window) })
        #expect(late.window === window)
        let never = await settle(launching: { _ in true }, sight: { _ in .waiting })
        #expect(never.window == nil && never.looks == ResumeBinding.attempts)
    }

    @Test func theLongWaitEndsWhenTheLaunchPeriodDoes() async {
        let result = await settle(launching: { $0 < 6 }, sight: { _ in .waiting })
        #expect(result.window == nil && result.looks == 6)
    }

    @Test func severalWindowsAreStillNeverChosenBetween() async {
        let result = await settle(launching: { _ in true }, sight: { _ in .ambiguous })
        #expect(result.window == nil && result.looks == 1)
    }

    @Test func onlyARecentLaunchCountsAsStarting() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(RestorePace.launching(now, now: now))
        #expect(RestorePace.launching(now.addingTimeInterval(-11), now: now))
        #expect(!RestorePace.launching(now.addingTimeInterval(-12), now: now))
        #expect(!RestorePace.launching(now.addingTimeInterval(1), now: now))
        #expect(!RestorePace.launching(nil, now: now))
    }

    @Test func startingAppsGoLastInAStableOrder() {
        #expect(RestorePace.ordered([1, 2, 3, 4, 5]) { $0 == 1 || $0 == 3 } == [2, 4, 5, 1, 3])
    }
}
