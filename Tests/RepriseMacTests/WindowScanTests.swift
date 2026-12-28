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
