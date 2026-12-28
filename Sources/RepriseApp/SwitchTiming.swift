import Foundation

struct SwitchReport: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case completed, focusFailed, failed, incomplete
    }

    /// Counts only forward decisions. No identifiers or per-app history.
    struct Routes: Equatable, Sendable {
        var hidden = 0
        var revealed = 0
        var shared = 0
        var ineligible = 0
    }

    let outcome: Outcome
    let total: Duration
    private(set) var preparation: Duration = .zero
    let applications: Duration
    let dock: Duration
    let storage: Duration
    let focus: Duration
    let dockRequests: Int
    private(set) var routes = Routes()
}

@MainActor
final class SwitchTiming {
    enum Stage {
        case preparation, applications, dock, storage, focus
    }

    private let now: () -> ContinuousClock.Instant
    private let start: ContinuousClock.Instant
    private var durations: [Stage: Duration] = [:]
    private var dockRequests = 0

    enum AppEvent { case hidden, revealed, shared, ineligible }
    private var routes = SwitchReport.Routes()

    func count(_ event: AppEvent) {
        switch event {
        case .hidden: routes.hidden += 1
        case .revealed: routes.revealed += 1
        case .shared: routes.shared += 1
        case .ineligible: routes.ineligible += 1
        }
    }

    init(now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.now = now
        start = now()
    }

    /// Callers measure nonoverlapping operations. A failed operation still counts.
    func measure<T>(_ stage: Stage, _ action: () throws -> T) rethrows -> T {
        let began = now()
        defer { durations[stage, default: .zero] += began.duration(to: now()) }
        return try action()
    }

    typealias Confirmation = @MainActor () throws -> Void

    /// Measure the start and the eventual confirmation as separate intervals.
    /// Other windows may be processed between them, so elapsed time between the
    /// two belongs to those operations. Count only starts that returned a ticket.
    func beginDock(_ start: () throws -> Confirmation?) rethrows -> Confirmation? {
        guard let confirm = try measure(.dock, start) else { return nil }
        dockRequests += 1
        return { try self.measure(.dock, confirm) }
    }

    func report(_ outcome: SwitchReport.Outcome) -> SwitchReport {
        SwitchReport(
            outcome: outcome,
            total: start.duration(to: now()),
            preparation: durations[.preparation, default: .zero],
            applications: durations[.applications, default: .zero],
            dock: durations[.dock, default: .zero],
            storage: durations[.storage, default: .zero],
            focus: durations[.focus, default: .zero],
            dockRequests: dockRequests,
            routes: routes
        )
    }
}
