import Foundation

/// Keeps apps that do not answer from delaying a workspace switch. Each request already has a timeout of at
/// most 0.4 seconds. This also limits how many of them can be spent in one scan.
package final class WindowScan {
    /// No request starts later than this, so a scan ends within the budget plus one request.
    package static let budget = Duration.seconds(1)
    /// A failed request that took this long is taken as a timeout, not a refusal.
    package static let slow = Duration.milliseconds(250)

    private let now: () -> ContinuousClock.Instant
    private let deadline: ContinuousClock.Instant
    private var timedOut = false
    /// False if the budget ended before every app had been asked.
    package private(set) var complete = true

    package init(now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.now = now
        deadline = now() + Self.budget
    }

    /// One blocking request to the current app. Skipped once that app has timed out or the budget is spent.
    package func ask<T>(_ request: () throws -> T) -> T? {
        guard !timedOut else { return nil }
        let start = now()
        guard start < deadline else {
            complete = false
            return nil
        }
        if let value = try? request() { return value }
        timedOut = start.duration(to: now()) >= Self.slow
        return nil
    }

    /// Reads one app after another and returns those that timed out.
    package func each<App>(_ apps: [App], read: (App) -> Void) -> [App] {
        apps.filter { app in
            timedOut = false
            read(app)
            return timedOut
        }
    }

    /// Wraps a check that reports a timeout as false. One slow answer speaks for the app's other windows.
    package static func patient<Window>(
        now: @escaping () -> ContinuousClock.Instant = { .now },
        sameApplication: @escaping (Window, Window) -> Bool, _ check: @escaping (Window) -> Bool
    ) -> (Window) -> Bool {
        var silent: [Window] = []
        return { window in
            guard !silent.contains(where: { sameApplication($0, window) }) else { return false }
            let start = now()
            if check(window) { return true }
            if start.duration(to: now()) >= slow { silent.append(window) }
            return false
        }
    }
}

extension ManagedWindow {
    /// For one pass over many windows.
    package static func closedCheck() -> (ManagedWindow) -> Bool {
        WindowScan.patient(sameApplication: { $0.sameApplication(as: $1) }) { $0.closed }
    }
}
