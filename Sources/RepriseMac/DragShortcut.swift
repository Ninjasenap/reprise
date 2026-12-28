import RepriseCore

/// One gesture owns this value and discards it on cancellation.
struct DragShortcut: Sendable {
    private(set) var pending: ZoneTemplate?
    private(set) var active: ZoneTemplate?
    private var sequence: UInt64 = 0

    init() {}

    mutating func request(_ template: ZoneTemplate) {
        sequence &+= 1
        pending = template
    }

    /// Repeating even the same layout key supersedes an in-flight lookup.
    func sameRequest(as captured: Self) -> Bool {
        sequence == captured.sequence && pending == captured.pending && active == captured.active
    }

    /// Call only after verifying motion, focus and a live press.
    mutating func promote() -> ZoneTemplate? {
        guard let template = pending else { return nil }
        pending = nil
        active = template
        return template
    }
}
