import Foundation

/// The caller controls timing and checks the same window on each attempt.
enum DragRelease {
    /// `live` covers deadline, permission, scope and input. `proven` receives the
    /// current frame and the frame from the directly preceding attempt, if any.
    @MainActor
    static func check(
        attempt: Int,
        expectedSize: CGSize,
        previous: inout CGRect?,
        live: () -> Bool,
        frame: () throws -> CGRect?,
        focused: () -> Bool,
        proven: (CGRect, CGRect?) -> Bool
    ) -> DragSafety.SettleStep {
        guard (0...DragSafety.settleAttempts).contains(attempt), valid(expectedSize), live() else {
            return .abort
        }
        let reading: CGRect?
        do { reading = try frame() }
        catch { return .abort }
        guard live() else { return .abort }

        if let current = reading {
            guard valid(current), current.size == expectedSize else { return .abort }
        }
        guard focused() else { return .abort }

        // A missing frame can only wait or abort. Clear the previous sample so
        // the secondary anchor still needs two consecutive matching frames.
        let moved = reading.map { proven($0, previous) } ?? false
        previous = reading
        return DragSafety.settle(attempt: attempt, moved: moved, live: live())
    }

    private static func valid(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    /// Uses the raw size, because `CGRect.width` and `height` hide negative values.
    /// Far edges must be finite and distinct from the origin after rounding.
    private static func valid(_ frame: CGRect) -> Bool {
        !frame.isNull && !frame.isInfinite && valid(frame.size)
            && frame.origin.x.isFinite && frame.origin.y.isFinite
            && frame.maxX.isFinite && frame.maxY.isFinite
            && frame.maxX > frame.origin.x && frame.maxY > frame.origin.y
    }
}
