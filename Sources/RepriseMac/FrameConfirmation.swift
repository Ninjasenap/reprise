import CoreGraphics
import Foundation

/// Confirms a completed Accessibility placement. Some apps apply position and size
/// asynchronously, so a mismatch gets a short, bounded time to settle.
/// This type never writes a size and never reports an unconfirmed frame as success.
@MainActor
enum FrameConfirmation {
    enum Failure: String, LocalizedError {
        case invalidTarget = "Den begärda placeringen är ogiltig."
        case invalidReading = "Fönstrets placering kunde inte läsas."
        case unconfirmed = "Fönstret fick inte den begärda ändringen."

        var errorDescription: String? { rawValue }
    }

    /// 155 ms in total. A correction restarts it once, so all pauses stay within 310 ms.
    private static let backoff: [TimeInterval] = [0.005, 0.010, 0.015, 0.025, 0.040, 0.060]

    /// Call after all AX writes have returned. Frames use the same coordinate space as `target`.
    /// - Parameters:
    ///   - read: Returns the live frame, or nil only when a verified window temporarily reports
    ///     no geometry. A nil reading uses the same pause budget as a mismatch. Errors and
    ///     malformed frames propagate immediately.
    ///   - reposition: Rewrites the requested origin only. Runs at most once, and only after two
    ///     consecutive equal frames show the requested size at the wrong origin. The caller must
    ///     revalidate the display, window owner and pointer input before writing.
    static func settle(
        target: CGRect,
        read: () throws -> CGRect?,
        reposition: (() throws -> Void)?,
        pause: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) throws -> CGRect {
        guard DragRelease.valid(target) else { throw Failure.invalidTarget }
        var correction = reposition
        var attempt = 0
        var previous: CGRect?

        while true {
            let observed = try read()
            if let frame = observed {
                guard DragRelease.valid(frame) else { throw Failure.invalidReading }
                if ManagedWindow.matches(frame, target) { return frame }

                if let correct = correction, frame == previous,
                   ManagedWindow.needsReposition(frame, target: target) {
                    correction = nil
                    try correct()
                    // Sample the corrected origin immediately with a fresh pause budget.
                    attempt = 0
                    previous = nil
                    continue
                }
            }

            // Missing geometry uses a retry and breaks the consecutive pair.
            previous = observed
            guard attempt < backoff.count else { throw Failure.unconfirmed }
            pause(backoff[attempt])
            attempt += 1
        }
    }
}
