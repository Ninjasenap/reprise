import ApplicationServices
import Foundation

/// Decides whether one Dock operation needs a write. Performs no system calls itself.
@MainActor
enum DockPreflight {
    static let attributes: [String] = [
        kAXRoleAttribute, kAXMinimizedAttribute, kAXSubroleAttribute, "AXFullScreen"
    ]

    /// When this returns false, the caller must still run its own `validateUnchanged`.
    static func needsWrite(
        _ target: Bool,
        policy: DockPolicy,
        verify: () throws -> Void,
        copy: () -> (AXError, CFArray?),
        legacy: (String) -> (AXError, CFTypeRef?),
        writable: () -> Bool
    ) throws -> Bool {
        // Owner and trust are rechecked around every request, whatever its outcome.
        func request<T>(_ body: () -> T) throws -> T {
            try verify()
            let result = body()
            try verify()
            return result
        }

        func fresh(_ attribute: String) throws -> CFTypeRef? {
            let (status, raw) = try request { legacy(attribute) }
            return try DockConfirmation.sample(status, raw)
        }

        let (status, values) = try request(copy)
        // Only an unimplemented batch call without a buffer may use single reads.
        if status != .notImplemented || values != nil {
            guard status == .success else { throw DockConfirmation.Failure.read(status.rawValue) }
            guard let values, CFArrayGetCount(values) == attributes.count,
                  attributes.indices.allSatisfy({ CFArrayGetValueAtIndex(values, $0) != nil })
            else { throw DockConfirmation.Failure.invalidValue }
        }

        // Decode on demand so irrelevant AX errors cannot affect a matching state.
        func slot(_ index: Int) throws -> CFTypeRef? {
            guard let values else { return try fresh(attributes[index]) }
            return (values as NSArray)[index] as AnyObject
        }

        let role = try string(slot(0))
        guard role == kAXWindowRole else { throw DockConfirmation.Failure.invalidValue }

        let minimized = try boolean(slot(1))
        if minimized == target { return false }

        // Asked before anything else about the write, so that the caller can tell a window in a Space of its
        // own from one that failed. Such a window need not say that it can be minimized.
        let fullScreen = try boolean(slot(3))
        guard !fullScreen else { throw DockConfirmation.Failure.fullScreen }

        guard try request(writable) else { throw DockConfirmation.Failure.invalidValue }

        let subrole = try string(slot(2))
        // The last read is always fresh, refusing a window that changed meanwhile.
        guard policy.permits(minimizing: target, isMinimized: minimized,
                             subrole: subrole, fullScreen: fullScreen),
              try boolean(fresh(kAXMinimizedAttribute)) == minimized
        else { throw DockConfirmation.Failure.invalidValue }
        return true
    }

    private static func string(_ raw: CFTypeRef?) throws -> String {
        guard let raw, CFGetTypeID(raw) == CFStringGetTypeID(), let value = raw as? String
        else { throw DockConfirmation.Failure.invalidValue }
        return value
    }

    // Casting to Bool alone would also accept ordinary NSNumber values.
    private static func boolean(_ raw: CFTypeRef?) throws -> Bool {
        guard let raw, CFGetTypeID(raw) == CFBooleanGetTypeID(), let value = raw as? Bool
        else { throw DockConfirmation.Failure.invalidValue }
        return value
    }
}
