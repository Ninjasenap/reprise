import Foundation
import RepriseCore

/// The workspace state behind a visible choice. A stale choice must never be saved.
@MainActor
struct SettingsZoneSelection {
    let id: UUID
    let visit: UUID
    let revision: Int64
    let modifier: ZoneModifier
    let name: String

    init(_ desktop: Desktop) {
        id = desktop.active.id
        visit = desktop.visit
        revision = desktop.revision
        modifier = desktop.active.options.dragModifier
        name = desktop.active.name
    }

    func apply(_ value: ZoneModifier, to desktop: Desktop) throws {
        try requireCurrent(desktop)
        try desktop.confirmCatalogue()
        try requireCurrent(desktop)
        guard value != modifier else { return }
        try desktop.configure(id) { $0.dragModifier = value }
    }

    private func requireCurrent(_ desktop: Desktop) throws {
        guard desktop.active.id == id, desktop.visit == visit,
              desktop.revision == revision,
              desktop.active.options.dragModifier == modifier
        else { throw Desktop.Problem.changed }
    }
}
