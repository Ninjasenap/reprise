import ApplicationServices
import Foundation

/// An immutable snapshot of the window attributes that determine visibility handling.
struct VisibilitySample: Equatable, Sendable {
    let standard: Bool
    let fullScreen: Bool
    let minimized: Bool

    @MainActor static let attributes: [String] = [
        kAXRoleAttribute, kAXSubroleAttribute, "AXFullScreen", kAXMinimizedAttribute
    ]

    private enum Failure: Error { case invalidSample }

    /// A fallback decision requires four valid slots, even for a nonstandard window.
    @MainActor static func decode(status: AXError, values: CFArray?) throws -> VisibilitySample {
        guard status == .success, let values, CFArrayGetCount(values) == attributes.count,
              attributes.indices.allSatisfy({ CFArrayGetValueAtIndex(values, $0) != nil })
        else { throw Failure.invalidSample }

        let slots = values as NSArray
        let role = try string(from: slots[0])
        let subrole = try string(from: slots[1])
        let fullScreen = try boolean(from: slots[2])
        let minimized = try boolean(from: slots[3])

        guard role == kAXWindowRole, isAccessibilityToken(subrole) else {
            throw Failure.invalidSample
        }

        return VisibilitySample(
            standard: subrole == kAXStandardWindowSubrole,
            fullScreen: fullScreen,
            minimized: minimized
        )
    }

    private static func string(from slot: Any) throws -> String {
        guard CFGetTypeID(slot as AnyObject) == CFStringGetTypeID(), let value = slot as? String
        else { throw Failure.invalidSample }
        return value
    }

    /// A conditional Bool cast alone can also accept ordinary NSNumber values.
    private static func boolean(from slot: Any) throws -> Bool {
        guard CFGetTypeID(slot as AnyObject) == CFBooleanGetTypeID(), let value = slot as? Bool
        else { throw Failure.invalidSample }
        return value
    }

    private static func isAccessibilityToken(_ value: String) -> Bool {
        func letter(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte)
        }
        let suffix = value.utf8.dropFirst(2)
        guard value.hasPrefix("AX"), let first = suffix.first, letter(first) else { return false }
        return suffix.dropFirst().allSatisfy { letter($0) || (48...57).contains($0) }
    }
}
