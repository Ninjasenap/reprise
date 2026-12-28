import Foundation
import RepriseCore

enum AgentProblem: String, LocalizedError {
    case label = "Ange en unik etikett med 1 till 40 synliga tecken på en rad."
    case alreadyCaptured = "Fönstret är redan valt för överlämningen."
    case full = "Du har redan valt så många fönster som en överlämning kan innehålla."
    case alreadyLinked = "Ett valt fönster är redan kopplat till den aktiva arbetsytan. Överlämningen gäller bara okopplade fönster."
    case wrongOwner = "Ett valt fönster hör till en annan arbetsyta. Rensa valen och börja om."
    case protectedBrowser = "Edge-fönster kan inte ingå, eftersom de kan höra till en arbetsytas egen profil. Koppla dem manuellt."
    case notVisible = "Varje valt fönster måste vara öppet och synligt på det aktuella skrivbordet, utan ett annat fönster från samma app på exakt samma plats."
    case missing = "Kopiera ett underlag innan du klistrar in en plan. Varje underlag kan bara användas en gång."
    case stale = "Planen hör till ett äldre underlag eller så har arbetsytorna ändrats. Kopiera ett nytt underlag."
    case expired = "Underlaget har slutat gälla. Kopiera ett nytt underlag."
    case incomplete = "Planen slutfördes inte. Arbetsytan kan ha bytts, men inga nya fönster kopplades. Kontrollera fönstrens lägen. Om Ångra placering är tillgänglig kan den återställa kvarvarande ändringar. Välj fönstren och kopiera ett nytt underlag för att försöka igen."

    var errorDescription: String? { rawValue }

    /// Ownership wins over the browser check, so the message names the actual conflict.
    static func rejection(owner: UUID?, active: UUID, browser: Bool) -> AgentProblem? {
        if let owner { return owner == active ? .alreadyLinked : .wrongOwner }
        return browser ? .protectedBrowser : nil
    }
}

/// Text for the local review, free of desktop access.
enum AgentPreview {
    static func message(switching: Bool, placing: Bool, temporary: Bool) -> String {
        var parts = [placing
            ? "Reprise kopplar fönstren till arbetsytan och placerar dem i zonerna."
            : "Planen byter bara arbetsyta. Den kopplar inga nya fönster."]
        if temporary {
            parts.append("Den föreslagna layouten är tillfällig. Den används bara för den här placeringen och sparas inte. Arbetsytans sparade layout ändras inte.")
        }
        if switching {
            parts.append("Kopplade och delade fönster visas, döljs och placeras som vid ett vanligt byte.")
        }
        parts.append(placing
            ? "Ångra placering återställer lägena, men inte kopplingarna eller bytet."
            : "Ångra placering återställer inte bytet.")
        parts.append("Planen kan bara användas en gång.")
        return parts.joined(separator: " ")
    }

    static func layoutLine(_ template: ZoneTemplate, temporary: Bool) -> String {
        let widths = template.widths.map { String($0) }.joined(separator: "/")
        let heights = template.heightText.replacingOccurrences(of: ";", with: " · ")
        return (temporary ? "Tillfällig layout, sparas inte" : "Sparad layout")
            + "  Bredder \(widths) % · Höjder per kolumn \(heights) %"
    }
}

/// Process-local captures and at most one outstanding handoff. Nothing here is saved.
@MainActor
final class AgentSession<Handle: AnyObject> {
    struct Capture {
        let id = UUID()
        let label: String
        let handle: Handle
    }

    struct Target {
        let capture: Capture
        let zone: Int
    }

    struct Review {
        fileprivate let token: UUID
        let workspace: AgentHandoff.Workspace
        let display: ConfigurationDisplay
        /// A one-use layout. Nil when the plan uses the saved one.
        let layout: ZoneTemplate?
        let targets: [Target]
        let omitted: [String]

        /// The layout that the target zones refer to.
        var template: ZoneTemplate { layout ?? workspace.template }

        /// The saved layout must be unchanged even when the plan brings its own.
        func requireCurrent(_ saved: ZoneTemplate?) throws {
            guard saved == workspace.template else { throw AgentProblem.stale }
        }
    }

    private struct Issue {
        let handoff: AgentHandoff
        let revision: Int64
        let visit: UUID
        let display: ConfigurationDisplay
    }

    private(set) var captures: [Capture] = []
    private var issue: Issue?
    var hasHandoff: Bool { issue != nil }
    var token: UUID? { issue?.handoff.token }

    /// Ends the outstanding handoff but keeps the selected windows.
    func withdraw() { issue = nil }

    func capture(_ handle: Handle, label raw: String, same: (Handle, Handle) -> Bool) throws {
        guard captures.count < AgentHandoff.maximumWindows else { throw AgentProblem.full }
        guard !captures.contains(where: { $0.handle === handle || same($0.handle, handle) }) else {
            throw AgentProblem.alreadyCaptured
        }
        guard let label = AgentHandoff.label(raw),
              !captures.contains(where: { $0.label.lowercased() == label.lowercased() })
        else { throw AgentProblem.label }
        captures.append(Capture(label: label, handle: handle))
        issue = nil
    }

    func prune(where closed: (Handle) -> Bool) {
        let count = captures.count
        captures.removeAll { closed($0.handle) }
        if captures.count != count { issue = nil }
    }

    func clear() {
        captures = []
        issue = nil
    }

    /// Prepare without replacing an outstanding handoff. Only `activate` makes it usable.
    /// Without captures, the handoff only permits a workspace switch.
    func prepare(workspaces: [AgentHandoff.Workspace], now: Date) throws -> AgentHandoff {
        try AgentHandoff(workspaces: workspaces,
                         windows: captures.map { .init(id: $0.id, label: $0.label) }, now: now)
    }

    func activate(_ handoff: AgentHandoff, revision: Int64, visit: UUID, display: ConfigurationDisplay) {
        issue = Issue(handoff: handoff, revision: revision, visit: visit, display: display)
    }

    /// `AgentHandoff.Failure.invalid` leaves the handoff available for a corrected paste.
    func review(_ data: Data, revision: Int64, visit: UUID, now: Date) throws -> Review {
        guard let issue else { throw AgentProblem.missing }
        guard issue.revision == revision, issue.visit == visit else { throw AgentProblem.stale }
        let plan: AgentHandoff.Plan
        do { plan = try issue.handoff.plan(data, now: now) }
        catch AgentHandoff.Failure.expired { throw AgentProblem.expired }
        catch AgentHandoff.Failure.stale { throw AgentProblem.stale }
        let targets = try plan.assignments.map { item in
            guard let capture = captures.first(where: { $0.id == item.window }) else { throw AgentProblem.stale }
            return Target(capture: capture, zone: item.zone)
        }.sorted { $0.zone < $1.zone }
        let used = Set(targets.map(\.capture.id))
        return Review(token: issue.handoff.token, workspace: plan.workspace, display: issue.display,
                      layout: plan.layout, targets: targets, omitted: captures.filter { !used.contains($0.id) }.map(\.label))
    }

    /// Call immediately before the first effect. A failed attempt cannot be replayed.
    func consume(_ review: Review, now: Date) throws {
        guard let issue, issue.handoff.token == review.token else { throw AgentProblem.missing }
        guard issue.handoff.valid(at: now) else { throw AgentProblem.expired }
        clear()
    }
}
