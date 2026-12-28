import AppKit

/// Supplementary proof of motion for one window handle whose first frame read
/// finished after the pointer had already left the press point.
/// The caller must keep using the same handle that produced `start`.
struct DragBaseline {
    private static let jitter: CGFloat = 1
    private static let minOffset: CGFloat = 3
    private static let minTravel: CGFloat = 10

    private let press: CGPoint
    private let start: CGRect
    private let anchor: CGPoint

    /// `before` and `after` are pointer samples taken on either side of the frame read.
    /// A nearly still pointer across the read ties `start` to `after`.
    init?(press: CGPoint, start: CGRect, before: CGPoint, after: CGPoint, held: Bool, elapsed: TimeInterval) {
        guard Self.eligible(press: press, start: start, before: before, after: after, held: held, elapsed: elapsed),
              Self.distance(before, after) <= Self.jitter else { return nil }
        self.press = press
        self.start = start
        anchor = after
    }

    private static func eligible(press: CGPoint, start: CGRect, before: CGPoint, after: CGPoint,
                                 held: Bool, elapsed: TimeInterval) -> Bool {
        guard held, elapsed.isFinite, elapsed >= 0, elapsed <= FocusRecovery.duration,
              valid(start), finite(press), finite(before), finite(after),
              start.contains(press), start.contains(before), start.contains(after) else { return false }
        let offset = distance(press, after)
        return offset > minOffset && offset <= DragSafety.maxLag
    }

    /// The initial read failed only the stability check. This value proves no motion.
    /// The gesture consumes it before the first existing frame probe, even on failure.
    struct Retry {
        private let press: CGPoint
        private let start: CGRect
        private let seed: CGPoint
        private let initialElapsed: TimeInterval

        init?(press: CGPoint, start: CGRect, before: CGPoint, after: CGPoint, held: Bool, elapsed: TimeInterval) {
            guard distance(before, after) > jitter,
                  eligible(press: press, start: start, before: before, after: after, held: held, elapsed: elapsed)
            else { return nil }
            self.press = press
            self.start = start
            seed = after
            initialElapsed = elapsed
        }

        func baseline(frame: CGRect, before: CGPoint, after: CGPoint, held: Bool,
                      elapsed: TimeInterval) -> DragBaseline? {
            guard elapsed >= initialElapsed, frame.origin == start.origin, frame.size == start.size,
                  distance(seed, before) <= jitter, distance(seed, after) <= jitter else { return nil }
            return DragBaseline(press: press, start: start, before: before, after: after,
                                held: held, elapsed: elapsed)
        }
    }

    /// Strict translation only. Edge-limited, lagging and resized frames never qualify.
    func translated(to frame: CGRect, point: CGPoint) -> Bool {
        guard Self.valid(frame), Self.finite(point),
              Self.distance(start.origin, frame.origin) >= Self.minTravel,
              Self.distance(anchor, point) >= Self.minTravel,
              Self.distance(press, point) >= Self.minTravel else { return false }
        return DragSafety.translated(from: start, to: frame, anchor: anchor, point: point)
    }

    /// Two early reads can still describe a stalled transition. Give direct
    /// evidence every chance before accepting the secondary anchor.
    func confirmed(to frame: CGRect, point: CGPoint, previous: CGRect?, attempt: Int) -> Bool {
        attempt == DragSafety.settleAttempts && previous == frame && translated(to: frame, point: point)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }

    private static func finite(_ point: CGPoint) -> Bool {
        point.x.isFinite && point.y.isFinite
    }

    /// Reads the raw size, because `width` and `height` hide negative values.
    private static func valid(_ frame: CGRect) -> Bool {
        !frame.isNull && !frame.isInfinite && finite(frame.origin)
            && frame.size.width.isFinite && frame.size.height.isFinite
            && frame.size.width > 0 && frame.size.height > 0
            && frame.maxX.isFinite && frame.maxY.isFinite
    }
}
