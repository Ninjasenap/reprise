import Foundation
import RepriseCore

enum DurableFailure: String, LocalizedError {
    case storage = "De sparade appkopplingarna kunde inte läsas eller sparas säkert. Inga kopplingar återställs från dem."
    case invalid = "Kopplingen kunde inte sparas säkert."
    case limit = "Det finns för många sparade appkopplingar. Ta bort någon och försök igen."
    case conflict = "De sparade appkopplingarna har ändrats. Försök igen."
    var errorDescription: String? { rawValue }
}

/// Where one ordinary app belongs. No workspace owns the app. Each has its own optional zone.
/// Stores the canonical bundle location alongside the bundle ID, using `~/` for apps in `~/Applications`.
/// Legacy links have no location. Holds no window title, document or executable path.
struct DurableLink: Equatable, Sendable {
    let app: LinkApp
    let workspaces: Set<UUID>
    /// Only for linked workspaces.
    let zones: [UUID: SharedZone]
    /// Workspaces where the user unlinked the app. It is not linked there again automatically.
    let excluded: Set<UUID>

    /// Removed workspaces can remain until the app's next change, so this exceeds the catalogue's limit.
    static let maximumWorkspaces = 64

    init?(app: LinkApp, workspaces: Set<UUID>, zones: [UUID: SharedZone] = [:], excluded: Set<UUID> = []) {
        guard !(workspaces.isEmpty && excluded.isEmpty), workspaces.isDisjoint(with: excluded),
              workspaces.count + excluded.count <= Self.maximumWorkspaces,
              zones.keys.allSatisfy(workspaces.contains),
              zones.values.allSatisfy({ UUID(uuidString: $0.display)?.uuidString == $0.display })
        else { return nil }
        self.app = app
        self.workspaces = workspaces
        self.zones = zones
        self.excluded = excluded
    }

    var appKey: AppKey { app.appKey }

    /// LaunchServices compares identifiers without regard to case.
    var key: String { app.bundleID.lowercased() }
}
