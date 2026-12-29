import CoreGraphics
import Foundation

/// Confirms a completed Accessibility placement. Some apps apply position and size
/// asynchronously, so a mismatch gets a short, bounded time to settle.
/// This type never writes a size and never reports an unconfirmed frame as success.
/// A window that sizes itself in rows and columns is accepted only when all the time has passed, since an app that is
/// slow to resize can look the same until then.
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

    /// Abort the pending origin write. A matching preflight alone cannot confirm a placement.
    private struct LateMatch: Error {
        let receipt: CGRect
    }

    /// Some windows keep the AppKit bottom-left when a resize should keep the AX top-left.
    /// Only this exact displacement can justify a position write that was not initially needed.
    struct ResizeCorrection {
        let displaced: CGRect
        private let target: CGRect

        init?(from original: CGRect, to target: CGRect, focused: () -> Bool) {
            let displaced = CGRect(origin: original.origin, size: target.size)
            guard DragRelease.valid(original), DragRelease.valid(target), DragRelease.valid(displaced),
                  original.minX == target.minX, original.maxY == target.maxY,
                  original.height != target.height, focused() else { return nil }
            self.displaced = displaced
            self.target = target
        }

        /// Writability and focus can block. Require the exact displacement again before writing.
        @MainActor
        func verify(writable: () throws -> Void, focused: () -> Bool,
                    read: () throws -> CGRect?) throws {
            try writable()
            guard focused(), let fresh = try read(), DragRelease.valid(fresh),
                  fresh == displaced || ManagedWindow.matches(fresh, target),
                  focused() else { throw Failure.unconfirmed }
            if fresh != displaced { throw LateMatch(receipt: fresh) }
        }
    }

    /// Call after all AX writes have returned. Frames use the same coordinate space as `target`.
    /// - Parameters:
    ///   - read: Returns the live frame, or nil only when a verified window temporarily reports
    ///     no geometry. A nil reading uses the same pause budget as a mismatch. Errors and
    ///     malformed frames propagate immediately.
    ///   - reposition: Rewrites the requested origin only. Runs at most once, and only after two
    ///     consecutive equal frames show the requested size at the wrong origin. The caller must
    ///     revalidate the display, window owner and pointer input before writing.
    ///   - resizeOnly: When supplied, both initial samples must show the exact displacement.
    ///   - focused: Rechecked around a final read when the resize completes before correction.
    static func settle(
        target: CGRect,
        read: () throws -> CGRect?,
        reposition: (() throws -> Void)?,
        resizeOnly: ResizeCorrection? = nil,
        focused: () -> Bool = { false },
        pause: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) throws -> CGRect {
        guard DragRelease.valid(target) else { throw Failure.invalidTarget }
        var correction = reposition
        var attempt = 0
        var previous: CGRect?

        while true {
            let observed = try read()
            // A gap or unrelated motion cancels the extra write, even if a later pair agrees.
            if let resizeOnly, observed != resizeOnly.displaced { correction = nil }
            if let frame = observed {
                guard DragRelease.valid(frame) else { throw Failure.invalidReading }
                if ManagedWindow.matches(frame, target) { return frame }

                if let correct = correction, frame == previous,
                   ManagedWindow.needsReposition(frame, target: target) {
                    correction = nil
                    do {
                        try correct()
                    } catch let late as LateMatch {
                        // The resize finished during preflight. Confirm once with the normal
                        // owner and input guards. Any drift or gap ends the attempt.
                        guard resizeOnly != nil, ManagedWindow.matches(late.receipt, target),
                              focused(), let fresh = try read(), DragRelease.valid(fresh),
                              fresh == late.receipt, focused() else { throw Failure.unconfirmed }
                        return fresh
                    }
                    // Sample the corrected origin immediately with a fresh pause budget.
                    attempt = 0
                    previous = nil
                    continue
                }
            }

            // The last pause is the longest, so equal frames on both sides of it are at rest.
            if attempt == backoff.count, let frame = observed, frame == previous,
               ManagedWindow.fitsInSteps(frame, target) { return frame }
            // Missing geometry uses a retry and breaks the consecutive pair.
            previous = observed
            guard attempt < backoff.count else { throw Failure.unconfirmed }
            pause(backoff[attempt])
            attempt += 1
        }
    }
}
