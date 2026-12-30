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

extension WindowScan {
    /// One look at the windows of several apps in any order, outside a switch. An answer that does not come speaks
    /// for the app's other windows: they are not asked in this look, so a silent app costs one timeout however many
    /// windows it has and however many questions each window gets.
    ///
    /// Unlike a scan, a look has no budget. One that stopped early would leave windows of apps that do answer
    /// unread, and the caller decides from a single look whether a window is shown or unlinked.
    package final class Pass<Window> {
        private let now: () -> ContinuousClock.Instant
        private let sameApplication: (Window, Window) -> Bool
        private var silent: [Window] = []

        package init(now: @escaping () -> ContinuousClock.Instant = { .now },
                     sameApplication: @escaping (Window, Window) -> Bool) {
            self.now = now
            self.sameApplication = sameApplication
        }

        /// True once a window of the same app has not answered in this look. Nothing is known about such a window.
        package func isSilent(_ window: Window) -> Bool { silent.contains { sameApplication($0, window) } }

        /// A request that throws when no answer comes. Nil also for a window that is not asked.
        package func ask<T>(_ window: Window, _ request: () throws -> T) -> T? {
            guard !isSilent(window) else { return nil }
            let start = now()
            if let value = try? request() { return value }
            note(window, since: start)
            return nil
        }

        /// A check that says false when no answer comes. False also for a window that is not asked.
        package func check(_ window: Window, _ check: () -> Bool) -> Bool {
            guard !isSilent(window) else { return false }
            let start = now()
            if check() { return true }
            note(window, since: start)
            return false
        }

        /// A failed request that took this long is a timeout, not a refusal.
        private func note(_ window: Window, since start: ContinuousClock.Instant) {
            if start.duration(to: now()) >= WindowScan.slow { silent.append(window) }
        }
    }
}

extension ManagedWindow {
    /// For one pass over many windows.
    package static func closedCheck() -> (ManagedWindow) -> Bool {
        WindowScan.patient(sameApplication: { $0.sameApplication(as: $1) }) { $0.closed }
    }

    /// For one look at windows of several apps.
    package static func pass() -> WindowScan.Pass<ManagedWindow> {
        WindowScan.Pass(sameApplication: { $0.sameApplication(as: $1) })
    }
}
