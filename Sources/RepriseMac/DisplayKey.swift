import AppKit
import CoreGraphics

public extension NSScreen {
    /// Scope a layout to a physical display when CoreGraphics supplies an identifier.
    var repriseKey: String? {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let value = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
        else { return nil }
        return CFUUIDCreateString(nil, value) as String
    }
}
