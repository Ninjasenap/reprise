import ApplicationServices
import Foundation

/// One fresh visibility sample and one focus lookup for a retained drag handle.
@MainActor
enum DragFocus {
    static func check(
        frontmost: () -> Bool,
        verify: () throws -> Void,
        copy: () -> (AXError, CFArray?),
        legacy: (String) throws -> CFTypeRef,
        observe: (Bool) -> Void,
        focus: () throws -> Bool
    ) -> Bool {
        // Check the owner on both sides, even if the request itself fails.
        func guarded<T>(_ read: () throws -> T) throws -> T {
            try verify()
            let reply = Result { try read() }
            try verify()
            return try reply.get()
        }

        guard frontmost() else { return false }
        do {
            let (status, values) = try guarded(copy)
            let sample: VisibilitySample
            if status == .notImplemented && values == nil {
                var slots: [CFTypeRef] = []
                for key in VisibilitySample.attributes {
                    // Preserve the scalar path's second role check before AXMinimized.
                    if key == kAXMinimizedAttribute {
                        let role = try guarded { try legacy(kAXRoleAttribute) }
                        guard CFGetTypeID(role) == CFStringGetTypeID(),
                              role as? String == kAXWindowRole else { return false }
                    }
                    slots.append(try guarded { try legacy(key) })
                }
                sample = try VisibilitySample.decode(status: .success, values: slots as CFArray)
            } else {
                sample = try VisibilitySample.decode(status: status, values: values)
            }

            guard sample.standard, !sample.fullScreen else { return false }
            observe(sample.minimized)
            guard !sample.minimized, frontmost(), try guarded(focus) else { return false }
            return frontmost()
        } catch { return false }
    }
}
