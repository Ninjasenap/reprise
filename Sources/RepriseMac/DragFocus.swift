import ApplicationServices
import Foundation

/// Read a fresh visibility sample for each lookup and each later focus check.
@MainActor
enum DragFocus {
    enum Rejection: Error {
        case unsupported, unavailable
        /// The element answered, and it is something else than a window, like Finder's desktop.
        case notWindow
    }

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
                let slot = try guarded(verify) { try legacy(key) }
                // What is no window is asked nothing more. The desktop would fail the next question.
                if key == kAXRoleAttribute, VisibilitySample.isOtherThanWindow(slot) { throw Rejection.notWindow }
                slots.append(slot)
            }
            sample = try decode(.success, slots as CFArray)
        } else {
            sample = try decode(status, values)
        }

        guard sample.standard, !sample.fullScreen else { throw Rejection.unsupported }
        observe(sample.minimized)
        guard !sample.minimized else { throw Rejection.unsupported }
    }

    private static func decode(_ status: AXError, _ values: CFArray?) throws -> VisibilitySample {
        do {
            return try VisibilitySample.decode(status: status, values: values)
        } catch VisibilitySample.Failure.notWindow {
            throw Rejection.notWindow
        }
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
