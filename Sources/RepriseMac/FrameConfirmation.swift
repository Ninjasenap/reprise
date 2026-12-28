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
    ///   - read: Returns the live frame. Its errors propagate immediately.
    ///   - reposition: Rewrites the requested origin only. Runs at most once, and only after two
    ///     equal readings show the requested size at the wrong origin. The caller must revalidate
    ///     screen and focus inside it and throw if either changed.
    static func settle(
        target: CGRect,
        read: () throws -> CGRect,
        reposition: (() throws -> Void)?,
        pause: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) throws -> CGRect {
        guard ManagedWindow.valid(target) else { throw Failure.invalidTarget }
        var correction = reposition
        var attempt = 0
        var observed = try validated(read)

        while !ManagedWindow.matches(observed, target) {
            guard attempt < backoff.count else { throw Failure.unconfirmed }
            pause(backoff[attempt])
            attempt += 1

            let previous = observed
            observed = try validated(read)

            // Equal readings at the requested size mean the origin was clamped, not still moving.
            if let correct = correction, observed == previous,
               ManagedWindow.needsReposition(observed, target: target) {
                correction = nil
                try correct()
                observed = try validated(read)
                // The corrected origin may also settle asynchronously.
                attempt = 0
            }
        }
        return observed
    }

    private static func validated(_ read: () throws -> CGRect) throws -> CGRect {
        let frame = try read()
        guard ManagedWindow.valid(frame) else { throw Failure.invalidReading }
        return frame
    }
}
