import RepriseCore

/// One gesture owns this value and discards it on cancellation.
struct DragShortcut: Sendable {
    private(set) var pending: ZoneTemplate?
    private(set) var active: ZoneTemplate?
    private var nextProbe: ContinuousClock.Instant?
    private var sequence: UInt64 = 0

    init() {}

    mutating func request(_ template: ZoneTemplate) {
        sequence &+= 1
        pending = template
        nextProbe = nil
    }

    /// Repeating even the same layout key supersedes an in-flight lookup.
    func sameRequest(as captured: Self) -> Bool {
        sequence == captured.sequence && pending == captured.pending && active == captured.active
    }

    /// A pending request may outlive its keys, but a probe must see stable input.
    func allowsBaseline(from captured: Self, direct: Bool, stableKeys: Bool) -> Bool {
        stableKeys && active == nil && sameRequest(as: captured) && (pending != nil || direct)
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
