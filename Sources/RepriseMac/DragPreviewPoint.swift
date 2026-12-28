import Foundation

/// One earlier pointer sample from the current gesture. Preview only, never
/// release evidence. The caller checks the modifier and gesture identity.
struct DragPreviewPoint {
    private static let maxAge: TimeInterval = 0.05

    let point: CGPoint
    let time: TimeInterval

    /// The frame must match the sample strictly, while the current pointer may lead it.
    func supportsPreview(
        from start: CGRect, to frame: CGRect, anchor: CGPoint, current: CGPoint, now: TimeInterval
    ) -> Bool {
        // Compare against the deadline to avoid subtraction rounding at the limit.
        guard time.isFinite, now.isFinite, now >= time, now <= time + Self.maxAge,
              DragRelease.valid(start), DragRelease.valid(frame),
              frame.contains(current),
              DragSafety.translated(from: start, to: frame, anchor: anchor, point: point)
        else { return false }
        let travel = hypot(current.x - anchor.x, current.y - anchor.y)
        return travel.isFinite && travel >= 5
            && hypot(current.x - point.x, current.y - point.y) <= DragSafety.maxLag
    }
}
