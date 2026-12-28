import AppKit
import RepriseCore

/// Short-lived input evidence. The event number pairs down with up, while the
/// global press counter also catches clicks whose monitor callback is delayed.
struct DragPress {
    // Two queued presses can observe the same global input counter. Keep a
    // separate lifetime for each down callback, including reentrant callbacks.
    let id = UUID()
    let input: UInt32
    let number: Int64
    let timestamp: TimeInterval
    let anchor: CGPoint
    let repeated: Bool
    private var observedDrag = false

    init?(clickCount: Int, input: UInt32, number: Int64, timestamp: TimeInterval,
          now: TimeInterval, anchor: CGPoint) {
        guard clickCount > 0, timestamp.isFinite, now.isFinite, timestamp <= now,
              clickCount == 1 || now - timestamp < FocusRecovery.duration else { return nil }
        self.input = input
        self.number = number
        self.timestamp = timestamp
        self.anchor = anchor
        repeated = clickCount > 1
    }

    func canProbe(flags: NSEvent.ModifierFlags, modifier: ZoneModifier) -> Bool {
        !repeated || DragSafety.matches(flags, modifier: modifier)
    }

    func excludesAdjustment(flags: NSEvent.ModifierFlags, modifier: ZoneModifier) -> Bool {
        repeated || DragSafety.excludesAdjustment(flags, escape: false, modifier: modifier)
    }

    func matches(time: TimeInterval, current: UInt32) -> Bool {
        current == input && time.isFinite && time >= timestamp
    }

    func canRelease(number: Int64, time: TimeInterval, current: UInt32) -> Bool {
        number == self.number && matches(time: time, current: current)
    }

    /// Keep a tiny drag eligible for a shortcut, but never let it prove movement.
    mutating func moved(event: CGPoint?, live: CGPoint) -> Bool {
        observedDrag = true
        guard let event else { return true } // No event position to prove jitter.
        return !FocusRecovery.near(anchor, event) || !FocusRecovery.near(anchor, live)
    }

    /// A shortcut can arrive before the first queued drag notification.
    func canRequest(at live: CGPoint) -> Bool {
        observedDrag || !FocusRecovery.near(anchor, live)
    }
}

/// Bounded focus re-check for one press. Closes permanently on motion, timeout or cancellation.
struct FocusRecovery {
    struct Input { var now: TimeInterval, pointer: CGPoint, leftDown: Bool, escape: Bool }
    static let duration: TimeInterval = 0.1
    static let interval: TimeInterval = 0.03

    let anchor: CGPoint
    let startedAt: TimeInterval
    var excluded = false
    private(set) var open = true
    private var nextProbe: TimeInterval

    init(anchor: CGPoint, startedAt: TimeInterval, excluded: Bool = false) {
        self.anchor = anchor
        self.startedAt = startedAt
        self.excluded = excluded
        // Try the first display tick, then throttle further retries.
        nextProbe = startedAt + 1.0 / 60
    }

    static func near(_ anchor: CGPoint, _ point: CGPoint) -> Bool {
        hypot(point.x - anchor.x, point.y - anchor.y) <= 1
    }

    @discardableResult
    mutating func valid(_ input: Input) -> Bool {
        open = open && input.leftDown && !input.escape && input.now >= startedAt
            && input.now - startedAt < Self.duration
            && Self.near(anchor, input.pointer)
        return open
    }

    mutating func due(_ input: Input, enabled: Bool = true) -> Bool {
        guard valid(input), enabled, input.now >= nextProbe else { return false }
        nextProbe = input.now + Self.interval
        return true
    }

    /// Returns a frame only for a new window. `live` runs after the slow frame read.
    mutating func acquire<W>(_ found: W, replacing current: W?, same: (W, W) -> Bool,
                             frame: (W) -> CGRect?, live: () -> Input) -> CGRect? {
        guard open else { return nil }
        if let current, same(current, found) { return nil }
        let candidate = frame(found)
        guard valid(live()), let candidate, DragSafety.nearFrame(candidate, point: anchor) else { return nil }
        if current != nil { open = false } // At most one handle switch per press.
        return candidate
    }
}
