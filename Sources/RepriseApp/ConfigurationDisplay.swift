import AppKit
import RepriseMac

/// Pin the menu's target before Reprise takes focus. Screen order and pointer
/// location during review must never redirect an approved edit.
struct ConfigurationDisplay: Equatable {
    let id: UUID
    let name: String
    let frame: CGRect
    let area: CGRect
    let generation: UInt64

    func matches(_ connected: [Self]) -> Bool {
        let sameID = connected.filter { $0.id == id }
        guard sameID.count == 1, let current = sameID.first else { return false }
        // CGRect can compare equal after normalizing a negative width or height.
        return Self.valid(frame) && Self.valid(area) && Self.valid(current.frame)
            && Self.valid(current.area) && current == self && frame.contains(area)
    }

    private static func valid(_ rect: CGRect) -> Bool {
        func axis(_ origin: CGFloat, _ length: CGFloat) -> Bool {
            let end = origin + length
            return length > 0 && length.isFinite
                && origin.isFinite && end.isFinite && origin.ulp <= 1 && end.ulp <= 1 && end > origin
        }
        return axis(rect.origin.x, rect.size.width) && axis(rect.origin.y, rect.size.height)
    }

    @MainActor
    static func capture(_ screen: NSScreen?, generation: UInt64) -> Self? {
        guard let screen, let id = screen.repriseKey.flatMap(UUID.init(uuidString:)) else { return nil }
        return Self(id: id, name: screen.localizedName, frame: screen.frame,
                    area: screen.visibleFrame, generation: generation)
    }

    @MainActor
    func verify(generation: UInt64) throws {
        _ = try verifiedScreen(generation: generation)
    }

    /// Resolve against one snapshot. A second screen with the same ID disqualifies both.
    @MainActor
    func verifiedScreen(generation: UInt64) throws -> NSScreen {
        let screens = NSScreen.screens.compactMap { screen in
            Self.capture(screen, generation: generation).map { (screen, $0) }
        }
        guard matches(screens.map({ $0.1 })), let screen = screens.first(where: { $0.1 == self })?.0 else {
            throw Desktop.Problem.displayChanged
        }
        return screen
    }
}
