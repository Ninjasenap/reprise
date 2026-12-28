import Foundation
import RepriseCore

/// Manual save-only and removal of a workspace's saved templates.
@MainActor
extension Desktop {
    enum SavedTemplateEdit { case save(ZoneTemplate), forget(ZoneTemplate) }

    /// Returns false only when the user declines. Every other failure is thrown.
    func editSavedTemplate(_ action: SavedTemplateEdit, project: UUID, revision expected: Int64,
                           visit original: UUID, approve: (ConfigurationProposal) -> Bool) throws -> Bool {
        func confirmCurrent() throws {
            guard visit == original, book.active == project else { throw Problem.changed }
            guard revision == expected else { throw Problem.staleProposal }
            try confirmCatalogue()
        }
        try confirmCurrent()

        let current = active.options
        var options = current
        var change = ["id": project.uuidString]
        switch action {
        case .save(let template):
            guard template.presetLayout == nil else { throw Problem.invalidProposal }
            guard !current.saved.contains(template) else { throw Problem.invalidProposal }
            change["op"] = "saveTemplate"
            change["name"] = template.name
            change["widths"] = template.widths.map { "\($0)" }.joined(separator: "/")
            // A proposal carries either rows or heights, never both.
            if template.hasIndependentSplits {
                change["heights"] = template.proposalHeights
            } else {
                change["rows"] = String(template.rows)
            }
            try options.saveTemplate(template)
        case .forget(let template):
            guard current.saved.contains(template) else { throw Problem.changed }
            change["op"] = "forgetTemplate"
            change["name"] = template.name
            try options.forgetTemplate(template.name)
        }
        // The native editor has authority over the list alone.
        var untouched = options
        untouched.saved = current.saved
        guard untouched == current else { throw Problem.invalidProposal }
        var intended = book
        try intended.setOptions(options, for: project)

        let payload: [String: Any] = ["version": ConfigurationSchema.version, "revision": expected, "changes": [change]]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes])
        let proposal = try previewConfiguration(data, only: project)
        guard proposal.revision == expected, proposal.before == book, proposal.after == intended
        else { throw Problem.invalidProposal }

        guard approve(proposal) else { return false }
        try confirmCurrent()
        try applyConfiguration(proposal)
        return true
    }
}
