import ApplicationServices
import Foundation

/// A fresh frame read for movement or surface checks in AppKit coordinates. No result is cached.
@MainActor
enum DragFrameRead {
    private enum Failure: Error { case invalidGeometry, invalidAttribute }

    /// `copy` runs exactly once. `legacy` replaces the whole read and only runs when
    /// the batch operation itself is unavailable, so the two sources never mix.
    /// A nil result means that a verified window temporarily lacks geometry.
    static func read(
        verify: () throws -> Void,
        copy: () -> (AXError, CFArray?),
        legacy: (String) -> (AXError, CFTypeRef?),
        primaryTop: () throws -> CGFloat
    ) throws -> CGRect? {
        try verify()
        let (status, values) = copy()
        // The owner must still match before any status is interpreted.
        try verify()

        let sample: CGRect?
        if status == .notImplemented, values == nil {
            // Read all three attributes even after a missing coordinate. An
            // invalid size or a lost owner must never turn into a retry.
            var slots: [AnyObject] = []
            for key in DragFrameSample.attributes {
                let (result, value) = legacy(key)
                try verify()
                if result == .success, let value {
                    slots.append(value)
                } else if key != kAXRoleAttribute, value == nil,
                          result == .noValue || result == .cannotComplete {
                    slots.append(kCFNull)
                } else {
                    throw Failure.invalidAttribute
                }
            }
            sample = try DragFrameSample.decode(status: .success, values: slots as CFArray)
        } else {
            sample = try DragFrameSample.decode(status: status, values: values)
        }
        guard let raw = sample else { return nil }
        // The decoder checks raw geometry. Conversion can still overflow.
        let frame = try ManagedWindow.flipped(raw, primaryTop: primaryTop())
        guard DragRelease.valid(frame) else { throw Failure.invalidGeometry }
        return frame
    }
}
