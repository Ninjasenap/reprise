import Foundation
import RepriseMac

/// Restores focus after a committed switch without silently choosing another window.
@MainActor
enum SwitchFocus {
    /// How long an app has to confirm an activation that it has been sent. `NSRunningApplication.activate` only
    /// sends the request, so the first read can come before the app has acted on it. The time is counted from the
    /// first read that the app answered without being frontmost. It is the most that an unconfirmed switch adds on
    /// the main thread, besides the reads themselves. A switch that is confirmed at the first read waits for nothing.
    static let patience: Duration = .milliseconds(200)
    /// Between two reads.
    static let pause: TimeInterval = 0.008

    /// Sleeps until the next read, for as long as `patience` lasts from the first call. For `restore(again:)`.
    static func bounded(by patience: Duration = patience) -> () -> Bool {
        var deadline: ContinuousClock.Instant?
        return {
            let now = ContinuousClock.now
            let end = deadline ?? now + patience
            deadline = end
            guard now < end else { return false }
            Thread.sleep(forTimeInterval: pause)
            return true
        }
    }

    private enum Step<Value> { case value(Value), failed, interrupted }

    /// Focuses the first visible window once and reports whether that same window was confirmed.
    /// An empty or fully minimized list succeeds because there is nothing to focus.
    ///
    /// The activation is never repeated. Only the read is: while the app answers that it is not frontmost yet,
    /// `again` decides whether to read once more, and it owns the pause and the bound. A read without an answer
    /// ends the wait at once, since it can itself have taken as long as the app's timeout. Input is checked
    /// around every read.
    static func restore<Window>(
        _ windows: [Window],
        uninterrupted: () -> Bool,
        attempt: (Window) throws -> SwitchAttempt,
        confirmed: (Window) -> SwitchReading,
        again: () -> Bool = { false }
    ) -> SwitchOutcome.Focus {
        // A failing operation still gets its trailing input check.
        func checked<Value>(_ operation: () throws -> Value) -> Step<Value> {
            guard uninterrupted() else { return .interrupted }
            let value = try? operation()
            guard uninterrupted() else { return .interrupted }
            return value.map { .value($0) } ?? .failed
        }

        for window in windows {
            switch checked({ try attempt(window) }) {
            case .interrupted: return .interrupted
            case .failed: return .refused
            case .value(.minimized): continue
            case .value(.activated): break
            }
            var reads = 0
            while true {
                guard case .value(let reading) = checked({ confirmed(window) }) else { return .interrupted }
                reads += 1
                switch reading {
                case .confirmed: return .confirmed(reads: reads)
                case .unavailable: return .unconfirmed(reads: reads, answered: false)
                case .pending: guard again() else { return .unconfirmed(reads: reads, answered: true) }
                }
            }
        }
        return .nothingToFocus
    }
}
