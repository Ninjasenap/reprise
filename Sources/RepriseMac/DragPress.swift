import AppKit
import RepriseCore

/// Short-lived input evidence. The event number pairs down with up.
struct DragPress {
    /// A repeated click must be recent. Its callback may otherwise belong to an earlier press.
    static let freshness: TimeInterval = 0.1

    /// The system press counter can trail a press by this long. Measured on macOS 27.4 at 70 to 430 ms.
    static let counterDelay: TimeInterval = 0.5

    // A separate lifetime for each down callback, including reentrant callbacks.
    let id = UUID()
    private let counter: UInt32
    /// An earlier press was so recent that the counter may still owe it too.
    private let follows: Bool
    let number: Int64
    let timestamp: TimeInterval
    let anchor: CGPoint
    let repeated: Bool
    private var observedDrag = false

    init?(clickCount: Int, counter: UInt32, number: Int64, timestamp: TimeInterval,
          now: TimeInterval, anchor: CGPoint, previous: TimeInterval? = nil) {
        guard clickCount > 0, timestamp.isFinite, now.isFinite, timestamp <= now,
              clickCount == 1 || now - timestamp < Self.freshness else { return nil }
        self.counter = counter
        self.number = number
        self.timestamp = timestamp
        self.anchor = anchor
        follows = previous.map { timestamp - $0 < Self.counterDelay } ?? false
        repeated = clickCount > 1
    }

    func excludesAdjustment(flags: NSEvent.ModifierFlags, modifier: ZoneModifier) -> Bool {
        repeated || DragSafety.excludesAdjustment(flags, escape: false, modifier: modifier)
    }

    func matches(time: TimeInterval) -> Bool {
        time.isFinite && time >= timestamp
    }

    func canRelease(number: Int64, time: TimeInterval) -> Bool {
        number == self.number && matches(time: time)
    }

    /// True while the counter may still be about to report this press or the one just before it.
    func awaitsCounter(_ current: UInt32, now: TimeInterval) -> Bool {
        (current == counter || follows) && now >= timestamp && now - timestamp < Self.counterDelay
    }

    /// Keep a tiny drag eligible for a shortcut, but never let it prove movement.
    mutating func moved(event: CGPoint?, live: CGPoint) -> Bool {
        observedDrag = true
        guard let event else { return true } // No event position to prove jitter.
        return !Self.near(anchor, event) || !Self.near(anchor, live)
    }

    private static func near(_ anchor: CGPoint, _ point: CGPoint) -> Bool {
        hypot(point.x - anchor.x, point.y - anchor.y) <= 1
    }

    /// A shortcut can arrive before the first queued drag notification.
    func canRequest(at live: CGPoint) -> Bool {
        observedDrag || !Self.near(anchor, live)
    }
}
