import ApplicationServices
import Foundation

/// Decodes one Dock confirmation sample from a single batched AX read.
/// Performs no system calls itself. Owner checks and deadlines belong to the caller.
@MainActor
enum DockReadback {
    private static let core: [String] = [kAXRoleAttribute, kAXMinimizedAttribute]
    private static let restore: [String] = core + [kAXSubroleAttribute, "AXFullScreen"]

    /// One fresh observation. Every request is enclosed by owner checks.
    static func observe(
        verify: () throws -> Void,
        copy: ([String]) -> (AXError, CFArray?),
        legacy: (String) -> (AXError, CFTypeRef?)
    ) throws -> Bool {
        func guarded<T>(_ request: () -> T) throws -> T {
            try verify()
            let reply = request()
            try verify()
            return reply
        }
        guard let minimized = try read(
            restoring: false,
            copy: { names in try guarded { copy(names) } },
            legacy: { name in try guarded { legacy(name) } }
        ) else { throw DockConfirmation.Failure.timeout }
        return minimized
    }

    /// Returns the minimized state, or nil when this sample is inconclusive.
    static func read(
        restoring: Bool,
        copy: ([String]) throws -> (AXError, CFArray?),
        legacy: (String) throws -> (AXError, CFTypeRef?)
    ) throws -> Bool? {
        let attributes = restoring ? restore : core
        let (status, values) = try copy(attributes)

        // Only an unimplemented batch call without a buffer may use single reads.
        if status != .notImplemented || values != nil {
            guard try DockConfirmation.sample(status, values) != nil else { return nil }
            guard let values, CFArrayGetCount(values) == attributes.count else {
                throw DockConfirmation.Failure.invalidValue
            }
        }

        // Decode on demand so irrelevant restore slots cannot affect the result.
        func slot(_ index: Int) throws -> CFTypeRef? {
            if let values {
                // A raw null pointer is malformed. A CFNull object is an absent value.
                guard CFArrayGetValueAtIndex(values, index) != nil else {
                    throw DockConfirmation.Failure.invalidValue
                }
                return try decode((values as NSArray)[index] as AnyObject)
            }
            let (status, raw) = try legacy(attributes[index])
            guard let value = try DockConfirmation.sample(status, raw) else { return nil }
            return try decode(value)
        }

        // Read both core slots first so a transient one cannot hide a fatal one.
        let role = try token(slot(0))
        if let role, role != kAXWindowRole { throw DockConfirmation.Failure.invalidValue }
        let minimized = try boolean(slot(1))
        if restoring, minimized == false {
            // AppKit can expose AXDialog until the restore has finished.
            let subrole = try token(slot(2))
            let fullScreen = try boolean(slot(3))
            guard subrole == kAXStandardWindowSubrole, fullScreen == false else { return nil }
        }
        return role == nil ? nil : minimized
    }

    private static func decode(_ raw: CFTypeRef) throws -> CFTypeRef? {
        let typeID = CFGetTypeID(raw)
        if typeID == CFNullGetTypeID() { return nil }
        guard typeID == AXValueGetTypeID() else { return raw }

        // The CF type ID check above makes this cast safe.
        let value = raw as! AXValue
        var error = AXError.success
        guard AXValueGetType(value) == .axError, AXValueGetValue(value, .axError, &error)
        else { throw DockConfirmation.Failure.invalidValue }
        // An embedded success code carries no value, so sample rejects it.
        return try DockConfirmation.sample(error, nil)
    }

    /// A delayed subrole must still be a well-formed AX token.
    private static func token(_ raw: CFTypeRef?) throws -> String? {
        guard let raw else { return nil }
        guard CFGetTypeID(raw) == CFStringGetTypeID(), let value = raw as? String, value.hasPrefix("AX")
        else { throw DockConfirmation.Failure.invalidValue }
        func letter(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) }
        let suffix = value.utf8.dropFirst(2)
        guard let first = suffix.first, letter(first),
              suffix.dropFirst().allSatisfy({ letter($0) || (48...57).contains($0) })
        else { throw DockConfirmation.Failure.invalidValue }
        return value
    }

    // Casting to Bool alone would also accept ordinary NSNumber values.
    private static func boolean(_ raw: CFTypeRef?) throws -> Bool? {
        guard let raw else { return nil }
        guard CFGetTypeID(raw) == CFBooleanGetTypeID(), let value = raw as? Bool
        else { throw DockConfirmation.Failure.invalidValue }
        return value
    }
}
