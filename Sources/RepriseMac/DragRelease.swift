import Foundation

/// The caller controls timing and checks the same window on each attempt.
enum DragRelease {
    /// `live` covers deadline, permission, scope and input. `settled` compares the frame with the
    /// drag that led to it. Dropping also requires the same frame in the directly preceding attempt.
    @MainActor
    static func check(
        attempt: Int,
        previous: inout CGRect?,
        live: () -> Bool,
        frame: () -> CGRect?,
        settled: (CGRect) -> Bool
    ) -> DragSafety.SettleStep {
        guard (0...DragSafety.settleAttempts).contains(attempt), live() else { return .abort }
        // The window server always knows a visible window, so a missing frame is final.
        guard let current = frame(), valid(current), live() else { return .abort }
        let resting = previous == current
        previous = current
        return DragSafety.settle(attempt: attempt, moved: settled(current) && resting, live: live())
    }

    private static func valid(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    /// Uses the raw size, because `CGRect.width` and `height` hide negative values.
    /// Far edges must be finite and distinct from the origin after rounding.
    static func valid(_ frame: CGRect) -> Bool {
        !frame.isNull && !frame.isInfinite && valid(frame.size)
            && frame.origin.x.isFinite && frame.origin.y.isFinite
            && frame.maxX.isFinite && frame.maxY.isFinite
            && frame.maxX > frame.origin.x && frame.maxY > frame.origin.y
    }
}
