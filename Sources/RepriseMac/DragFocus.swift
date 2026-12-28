import ApplicationServices
import Foundation

/// Read a fresh visibility sample for each lookup and each later focus check.
@MainActor
enum DragFocus {
    enum Rejection: Error { case unsupported, unavailable }

    /// One guarded batch, or the ordered scalar fallback. Requires a standard,
    /// visible window. Only observe Dock state for an eligible role and mode.
    static func requireVisible(
        verify: () throws -> Void,
        copy: () -> (AXError, CFArray?),
        legacy: (String) throws -> CFTypeRef,
        observe: (Bool) -> Void
    ) throws {
        let (status, values) = try guarded(verify, copy)
        let sample: VisibilitySample
        if status == .notImplemented && values == nil {
            var slots: [CFTypeRef] = []
            for key in VisibilitySample.attributes {
                // Preserve the scalar path's second role check before AXMinimized.
                if key == kAXMinimizedAttribute {
                    let role = try guarded(verify) { try legacy(kAXRoleAttribute) }
                    guard CFGetTypeID(role) == CFStringGetTypeID(),
                          role as? String == kAXWindowRole else { throw Rejection.unavailable }
                }
                slots.append(try guarded(verify) { try legacy(key) })
            }
            sample = try VisibilitySample.decode(status: .success, values: slots as CFArray)
        } else {
            sample = try VisibilitySample.decode(status: status, values: values)
        }

        guard sample.standard, !sample.fullScreen else { throw Rejection.unsupported }
        observe(sample.minimized)
        guard !sample.minimized else { throw Rejection.unsupported }
    }

    static func check(
        frontmost: () -> Bool,
        verify: () throws -> Void,
        copy: () -> (AXError, CFArray?),
        legacy: (String) throws -> CFTypeRef,
        observe: (Bool) -> Void,
        focus: () throws -> Bool
    ) -> Bool {
        guard frontmost() else { return false }
        do {
            try requireVisible(verify: verify, copy: copy, legacy: legacy, observe: observe)
            guard frontmost(), try guarded(verify, focus) else { return false }
            return frontmost()
        } catch { return false }
    }

    /// Check the owner on both sides, even if the request itself fails.
    private static func guarded<T>(
        _ verify: () throws -> Void,
        _ read: () throws -> T
    ) throws -> T {
        try Task.checkCancellation()
        try verify()
        try Task.checkCancellation()
        let reply = Result { try read() }
        try verify()
        try Task.checkCancellation()
        return try reply.get()
    }
}
