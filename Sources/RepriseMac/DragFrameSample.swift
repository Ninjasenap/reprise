import ApplicationServices
import Foundation

/// Decodes one batched AX read of a window's frame during a drag.
@MainActor
enum DragFrameSample {
    static let attributes: [String] = [
        kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute
    ]

    private enum Failure: Error { case invalidSample }

    /// Returns raw, unflipped AX geometry, or nil when a valid window is only
    /// missing geometry and the read may be retried. Anything else throws.
    static func decode(status: AXError, values: CFArray?) throws -> CGRect? {
        guard status == .success, let values, CFArrayGetCount(values) == attributes.count,
              attributes.indices.allSatisfy({ CFArrayGetValueAtIndex(values, $0) != nil })
        else { throw Failure.invalidSample }

        let slots = values as NSArray
        try requireWindowRole(slots[0])

        // Decode both slots before allowing a retry, so a missing value
        // cannot hide a malformed one.
        let origin = try position(from: slots[1])
        let extent = try size(from: slots[2])
        guard let origin, let extent else { return nil }

        let frame = CGRect(origin: origin, size: extent)
        guard DragRelease.valid(frame) else { throw Failure.invalidSample }
        return frame
    }

    private static func requireWindowRole(_ slot: Any) throws {
        guard CFGetTypeID(slot as AnyObject) == CFStringGetTypeID(),
              let role = slot as? String, role == kAXWindowRole
        else { throw Failure.invalidSample }
    }

    private static func position(from slot: Any) throws -> CGPoint? {
        guard let value = try geometry(from: slot, type: .cgPoint) else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue(value, .cgPoint, &point), point.x.isFinite, point.y.isFinite
        else { throw Failure.invalidSample }
        return point
    }

    private static func size(from slot: Any) throws -> CGSize? {
        guard let value = try geometry(from: slot, type: .cgSize) else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value, .cgSize, &size),
              size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0
        else { throw Failure.invalidSample }
        return size
    }

    /// Returns nil only for a null slot or a retryable per-slot AX error.
    private static func geometry(from slot: Any, type: AXValueType) throws -> AXValue? {
        let object = slot as AnyObject
        let typeID = CFGetTypeID(object)
        if typeID == CFNullGetTypeID() { return nil }
        guard typeID == AXValueGetTypeID() else { throw Failure.invalidSample }

        // The CF type ID check above makes this cast safe.
        let value = object as! AXValue
        let actualType = AXValueGetType(value)
        if actualType == type { return value }

        var error = AXError.success
        guard actualType == .axError, AXValueGetValue(value, .axError, &error),
              error == .noValue || error == .cannotComplete
        else { throw Failure.invalidSample }
        return nil
    }
}
