import RepriseCore

/// One gesture owns this value and discards it on cancellation.
struct DragShortcut: Sendable {
    private(set) var pending: ZoneTemplate?
    private(set) var active: ZoneTemplate?
    private var nextProbe: ContinuousClock.Instant?

    init() {}

    mutating func request(_ template: ZoneTemplate) {
        pending = template
        nextProbe = nil
    }

    /// Try a new request immediately, then bound AX work during unproven motion.
    mutating func probeDue(at now: ContinuousClock.Instant) -> Bool {
        guard pending != nil, nextProbe.map({ now >= $0 }) ?? true else { return false }
        nextProbe = now + .milliseconds(30)
        return true
    }

    /// Call only after verifying motion, focus and a live press.
    mutating func promote() -> ZoneTemplate? {
        guard let template = pending else { return nil }
        pending = nil
        nextProbe = nil
        active = template
        return template
    }
}
