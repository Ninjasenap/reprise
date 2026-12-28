import Foundation
import RepriseCore

/// A menu action may run after focus, display configuration or the project changed.
/// The action has no way to acquire or substitute another window.
@MainActor
struct ZoneCommand<Window: AnyObject, Display: AnyObject> {
    let window: Window
    let display: Display
    let generation: UInt64
    let area: CGRect
    let project: UUID
    let template: ZoneTemplate

    func destination(_ index: Int, on current: Display?, generation: UInt64, area: CGRect,
                     project: UUID, template: ZoneTemplate, eligible: (Window) -> Bool) -> CGRect? {
        guard current === display, self.generation == generation, self.area == area,
              self.project == project, self.template == template else { return nil }
        let frames = template.frames(in: area)
        guard frames.indices.contains(index), eligible(window) else { return nil }
        return frames[index]
    }
}
