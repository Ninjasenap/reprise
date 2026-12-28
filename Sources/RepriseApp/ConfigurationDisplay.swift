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
        return sameID.count == 1 && sameID[0] == self &&
            !area.isEmpty && !frame.isInfinite && frame.contains(area)
    }

    @MainActor
    static func capture(_ screen: NSScreen?, generation: UInt64) -> Self? {
        guard let screen, let id = screen.repriseKey.flatMap(UUID.init(uuidString:)) else { return nil }
        return Self(id: id, name: screen.localizedName, frame: screen.frame,
                    area: screen.visibleFrame, generation: generation)
    }

    @MainActor
    func verify(generation: UInt64) throws {
        guard matches(NSScreen.screens.compactMap({ Self.capture($0, generation: generation) })) else {
            throw Desktop.Problem.displayChanged
        }
    }
}
