import Foundation

/// One earlier pointer sample from the current gesture. Preview only, never
/// release evidence. The caller checks the modifier and gesture identity.
struct DragPreviewPoint {
    private static let maxAge: TimeInterval = 0.05
    private static let axisTolerance: CGFloat = 3

    let point: CGPoint
    let time: TimeInterval

    /// The frame must match the sample strictly, while the current pointer may lead it.
    func supportsPreview(
        from start: CGRect, to frame: CGRect, anchor: CGPoint, current: CGPoint, now: TimeInterval
    ) -> Bool {
        guard Self.fresh(time, at: now),
              DragRelease.valid(start), DragRelease.valid(frame),
              frame.contains(current),
              DragSafety.translated(from: start, to: frame, anchor: anchor, point: point)
        else { return false }
        let travel = hypot(current.x - anchor.x, current.y - anchor.y)
        return travel.isFinite && travel >= 5
            && hypot(current.x - point.x, current.y - point.y) <= DragSafety.maxLag
    }

    /// Checks that this read still shows a displaced, unresized window trailing the live
    /// pointer without reversed movement. The caller bounds how long this may keep a hint.
    func sustainsPreview(
        from start: CGRect, to frame: CGRect, anchor: CGPoint, current: CGPoint, now: TimeInterval
    ) -> Bool {
        guard Self.fresh(time, at: now), DragRelease.valid(start), DragRelease.valid(frame),
              start.size == frame.size, start.contains(anchor), frame.contains(current)
        else { return false }
        let dx = frame.minX - start.minX, dy = frame.minY - start.minY
        let px = current.x - anchor.x, py = current.y - anchor.y
        return hypot(dx, dy) >= 5 && hypot(px, py) >= 5
            && hypot(px - dx, py - dy) <= DragSafety.maxLag
            && Self.aligned(dx, px) && Self.aligned(dy, py)
            && dx * px + dy * py > 0
    }

    /// Opposite signs are accepted only when one displacement is within the tolerance.
    private static func aligned(_ frame: CGFloat, _ pointer: CGFloat) -> Bool {
        frame * pointer >= 0 || min(abs(frame), abs(pointer)) <= axisTolerance
    }

    fileprivate static func fresh(_ time: TimeInterval, at now: TimeInterval) -> Bool {
        // Compare against the deadline to avoid subtraction rounding at the limit.
        time.isFinite && now.isFinite && now >= time && now <= time + maxAge
    }
}

/// Provisional evidence for one gesture: one pointer sample, whether the last readable
/// frame gave a hint and when it last matched strictly. Never passed to release or learning.
struct DragPreviewEvidence {
    private(set) var prior: DragPreviewPoint?
    /// Time of the pointer sample behind the last strict match, not of the latest read.
    private(set) var matched: TimeInterval?
    var hinted = false

    init() {}

    /// Pass the preceding evidence's `matched` so that a repeated hint keeps its deadline.
    init(after result: DragActivation.Result, sample: DragPreviewPoint, matched: TimeInterval? = nil) {
        guard result != .cancel, result != .show else { return }
        prior = sample
        hinted = result == .hint
        self.matched = hinted ? matched : nil
    }

    /// A verified window may briefly lack geometry. Keep the same evidence with its original
    /// times, so a missing read can neither renew a deadline nor supply a new sample.
    func afterMissingFrame(_ result: DragActivation.Result) -> Self {
        result == .wait ? self : Self()
    }

    /// Only a strict match starts a hint or moves its deadline. Until that deadline,
    /// a visible hint may continue on a fresh read of the trailing window.
    mutating func supportsPreview(
        from start: CGRect, to frame: CGRect, anchor: CGPoint,
        probe: DragPreviewPoint, current: CGPoint, now: TimeInterval
    ) -> Bool {
        if let match = [prior, probe].compactMap({ $0 }).last(where: {
            $0.supportsPreview(from: start, to: frame, anchor: anchor, current: current, now: now)
        }) {
            matched = match.time
            return true
        }
        guard hinted, let matched, DragPreviewPoint.fresh(matched, at: now) else { return false }
        return probe.sustainsPreview(from: start, to: frame, anchor: anchor, current: current, now: now)
    }
}
