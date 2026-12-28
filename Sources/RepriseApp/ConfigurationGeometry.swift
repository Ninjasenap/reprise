import Foundation
import RepriseCore

/// Describes how a reviewed proposal affects the captured display.
/// Holds values only and is for local display, never for the proposing agent.
struct ConfigurationGeometry: Equatable {
    let summary: String
    /// The effective result, present only when exactly one existing project is affected.
    let diagram: ZoneTemplate?

    /// Returns nil when the proposal is bound to another display or has nothing to describe here.
    init?(proposal: ConfigurationProposal, display: UUID, name: String) {
        let bound = proposal.boundDisplay
        guard bound == nil || bound == display else { return nil }

        let key = display.uuidString
        var blocks: [String] = []
        var results: [ZoneTemplate] = []

        // Match by identity so that a rename or a reused name cannot hide a change.
        for new in proposal.after.projects {
            guard let old = proposal.before.projects.first(where: { $0.id == new.id }) else { continue }
            let override = new.options.byDisplay[key]
            let overrideChanged = old.options.byDisplay[key] != override
            let defaultChanged = old.layout != new.layout || old.options.custom != new.options.custom
            guard overrideChanged || defaultChanged else { continue }

            let previous = RecallPlacement(project: old, display: key, explicit: nil)
            let result = RecallPlacement(project: new, display: key, explicit: nil)

            var lines = ["Arbetsyta  \(ConfigurationReview.quotedName(new.name))"]
            if old.name != new.name {
                lines.append("Tidigare namn  \(ConfigurationReview.quotedName(old.name))")
            }
            lines.append("Resultat på skärmen  \(result.summary)")
            if let heights = ConfigurationReview.splitLabel(result.template) {
                lines.append("Höjder på skärmen  \(heights)")
            }
            if defaultChanged, !overrideChanged, override != nil {
                lines.append("Skärmens egen layout gäller fortfarande. Den nya standarden används inte här.")
            } else if previous.template == result.template {
                lines.append("Skärmen får samma layout som tidigare.")
            }
            blocks.append(lines.joined(separator: "\n"))
            results.append(result.template)
        }

        guard bound != nil || !blocks.isEmpty else { return nil }

        let screen = ConfigurationReview.quotedName(name)
        let heading = bound == nil
            ? "Resultat på \(screen)"
            : "I förslaget betyder ”current” skärmen \(screen) med id \(key)"
        if blocks.isEmpty {
            blocks.append("Ingen befintlig arbetsyta får ändrad layout på skärmen.")
        }

        summary = ([heading] + blocks).joined(separator: "\n\n")
        diagram = results.count == 1 ? results[0] : nil
    }
}
