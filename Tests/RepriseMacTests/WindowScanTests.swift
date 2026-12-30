import Foundation
import Testing
@testable import RepriseMac

/// Synthetic apps on a fake clock. No window or process is read.
@MainActor
struct WindowScanTests {
    private final class Clock {
        var time = ContinuousClock.now
        var requests = 0
    }
    private struct Silent: Error {}
    /// The longest any request in a scan may block.
    private static let timeout = Duration.milliseconds(400)

    private func scan(_ apps: [(windows: Int, answers: Bool)], cost: Duration = .milliseconds(1))
        -> (found: Int, silent: [Int], complete: Bool, elapsed: Duration, requests: Int) {
        let clock = Clock(), start = clock.time
        let scan = WindowScan(now: { clock.time })
        var found = 0
        func request(_ answers: Bool) throws {
            clock.requests += 1
            clock.time += answers ? cost : Self.timeout
            if !answers { throw Silent() }
        }
        let silent = scan.each(Array(apps.indices)) { index in
            let app = apps[index]
            guard scan.ask({ try request(app.answers) }) != nil else { return }
            for _ in 0..<app.windows where scan.ask({ try request(app.answers) }) != nil { found += 1 }
        }
        return (found, silent, scan.complete, start.duration(to: clock.time), clock.requests)
    }

    @Test func oneSilentAppCostsOneRequest() {
        let result = scan([(3, true), (20, false), (2, true)])
        #expect(result.found == 5 && result.silent == [1] && result.complete)
        #expect(result.requests == 4 + 1 + 3)
        #expect(result.elapsed < Self.timeout + .milliseconds(20))
    }

    @Test func anAppThatStopsAnsweringMidwayIsLeft() {
        let clock = Clock()
        let scan = WindowScan(now: { clock.time })
        let silent = scan.each([0]) { _ in
            #expect(scan.ask { 1 } == 1)
            for _ in 0..<10 {
                _ = scan.ask { () throws -> Int in
                    clock.requests += 1
                    clock.time += .milliseconds(300)
                    throw Silent()
                }
            }
        }
        #expect(silent == [0] && clock.requests == 1 && scan.complete)
    }

    @Test func manySilentAppsStayWithinTheBudget() {
        let result = scan(Array(repeating: (5, false), count: 40) + [(1, true)])
        #expect(result.elapsed <= WindowScan.budget + Self.timeout)
        #expect(result.silent == [0, 1, 2] && !result.complete && result.found == 0)
    }

    @Test func manySlowButHealthyWindowsStayWithinTheBudget() {
        let result = scan([(64, true), (64, true)], cost: .milliseconds(200))
        #expect(result.elapsed <= WindowScan.budget + .milliseconds(200))
        #expect(result.silent.isEmpty && !result.complete && result.found == 4)
    }

    @Test func aQuickRefusalIsNotATimeout() {
        let clock = Clock()
        let scan = WindowScan(now: { clock.time })
        var answers = 0
        let silent = scan.each([0]) { _ in
            #expect(scan.ask { throw Silent() } as Int? == nil)
            if scan.ask({ 1 }) != nil { answers += 1 }
        }
        #expect(silent.isEmpty && answers == 1 && scan.complete)
    }

    /// Tens name the app. Each window is asked two things, as the look for linked windows out of view does: whether
    /// it is closed, which says false when no answer comes, and whether it is out of view, which throws.
    private func look(_ windows: [Int], silent: Set<Int> = [], from quiet: Int? = nil, refuses: Set<Int> = [])
        -> (away: [Int], requests: [Int], elapsed: Duration, silent: [Int]) {
        let clock = Clock(), start = clock.time
        var requests: [Int] = []
        let pass = WindowScan.Pass<Int>(now: { clock.time }, sameApplication: { $0 / 10 == $1 / 10 })
        func answers(_ window: Int) -> Bool {
            requests.append(window)
            let answers = !silent.contains(window / 10) && quiet.map { window < $0 || window / 10 != $0 / 10 } ?? true
            clock.time += answers ? .milliseconds(1) : Self.timeout
            return answers
        }
        let away = windows.filter { window in
            // Never closed here, so a false answer is the ordinary one.
            guard !pass.check(window, { answers(window) && false }) else { return false }
            return pass.ask(window) { () throws -> Bool in
                guard answers(window), !refuses.contains(window) else { throw Silent() }
                return window % 2 == 1
            } == true
        }
        return (away, requests, start.duration(to: clock.time), windows.filter { pass.isSilent($0) })
    }

    @Test func aSilentAppCostsALookOneRequestHoweverManyWindowsItHas() {
        let windows = [10, 21, 11, 12, 23, 13, 14, 30, 31]
        let result = look(windows, silent: [1])
        #expect(result.away == [21, 23, 31])
        // One for the silent app, two for each window of the others.
        #expect(result.requests == [10, 21, 21, 23, 23, 30, 30, 31, 31])
        #expect(result.elapsed == Self.timeout + .milliseconds(8))
        #expect(result.silent == [10, 11, 12, 13, 14])
        // Before, every window of the silent app cost two timeouts.
        #expect(result.elapsed < Self.timeout * 2)
    }

    @Test func anAppThatStopsAnsweringDuringALookIsLeftFromThere() {
        let result = look([11, 21, 13, 15, 23], from: 13)
        #expect(result.away == [11, 21, 23])
        #expect(result.requests == [11, 11, 21, 21, 13, 23, 23])
        #expect(result.silent == [11, 13, 15])
    }

    /// A quick no is an answer. The app's other windows are still asked.
    @Test func aQuickRefusalDoesNotSilenceTheApp() {
        let result = look([11, 13, 15], refuses: [13])
        #expect(result.away == [11, 15] && result.silent.isEmpty)
        #expect(result.requests == [11, 11, 13, 13, 15, 15])
    }

    /// A look that stopped early would leave windows of apps that answer unread, and one look decides whether a
    /// window is shown or unlinked. So every app is asked, and each silent one costs one request.
    @Test func everyAppIsAskedInALook() {
        var windows: [Int] = []
        for app in 1...8 { windows += [1, 3, 5].map { app * 10 + $0 } }
        let result = look(windows, silent: [1, 2, 3, 4, 5, 6])
        #expect(result.away == [71, 73, 75, 81, 83, 85])
        #expect(result.requests.count == 6 + 12)
        #expect(result.elapsed == Self.timeout * 6 + .milliseconds(12))
    }

    @Test func aSilentAppIsAskedOnceWhetherItsWindowsAreClosed() {
        let clock = Clock()
        // Tens name the app. App 1 is silent, and window 21 is closed.
        let closed = WindowScan.patient(now: { clock.time }, sameApplication: { $0 / 10 == $1 / 10 }) { (window: Int) in
            clock.requests += 1
            if window / 10 == 1 { clock.time += .milliseconds(300) }
            return window == 21
        }
        #expect([10, 11, 12, 20, 21].filter(closed) == [21])
        #expect(clock.requests == 3)
    }
}
