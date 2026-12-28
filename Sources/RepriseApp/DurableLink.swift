import Foundation
import RepriseCore

enum DurableFailure: String, LocalizedError {
    case storage = "De sparade appkopplingarna kunde inte läsas eller sparas säkert. Inga kopplingar återställs från dem."
    case invalid = "Varje app kan bara ha en sparad koppling."
    case limit = "Det finns för många sparade appkopplingar. Ta bort någon och försök igen."
    case conflict = "De sparade appkopplingarna har ändrats. Försök igen."
    var errorDescription: String? { rawValue }
}

/// One explicit rule for an ordinary app. `app.workspace` owns the link.
/// Holds no window title, document or executable path.
struct DurableLink: Equatable, Sendable {
    let app: ResumeApp
    /// Workspaces besides the owner that may also show the app.
    let shares: Set<UUID>
    /// Optional placements, for the owner or a workspace in `shares`.
    let zones: [UUID: SharedZone]

    /// Follows the same rules as `WindowGroup`: the owner is never a share, and zones need sharing.
    init?(app: ResumeApp, shares: Set<UUID>, zones: [UUID: SharedZone]) {
        guard shares.count < ProjectBook.maximumProjects, !shares.contains(app.workspace),
              zones.isEmpty || !shares.isEmpty,
              zones.keys.allSatisfy({ $0 == app.workspace || shares.contains($0) }),
              zones.values.allSatisfy({ UUID(uuidString: $0.display)?.uuidString == $0.display })
        else { return nil }
        self.app = app
        self.shares = shares
        self.zones = zones
    }

    /// LaunchServices compares identifiers without regard to case.
    var key: String { app.bundleID.lowercased() }
}
