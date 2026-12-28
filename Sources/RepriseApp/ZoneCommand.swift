import Foundation
import RepriseCore

/// A menu action may run after focus, display configuration or the project changed.
/// The action has no way to acquire or substitute another window.
@MainActor
struct ZoneCommand<Window: AnyObject, Display: AnyObject> {
    let window: Window
    let display: Display
    let generation: UInt64
    let frame: CGRect
    let visit: UUID
    let revision: Int64
    let area: CGRect
    let project: UUID
    let template: ZoneTemplate

    func matches(visit: UUID, revision: Int64, generation: UInt64) -> Bool {
        self.visit == visit && self.revision == revision && self.generation == generation
    }

    func destination(_ index: Int, on current: Display?, generation: UInt64, area: CGRect,
                     frame: CGRect, visit: UUID, revision: Int64,
                     project: UUID, template: ZoneTemplate, eligible: (Window) -> Bool) -> CGRect? {
        guard matches(visit: visit, revision: revision, generation: generation),
              current === display, self.area == area, self.frame == frame,
              self.project == project, self.template == template else { return nil }
        let frames = template.frames(in: area)
        guard frames.indices.contains(index), eligible(window) else { return nil }
        return frames[index]
    }
}
