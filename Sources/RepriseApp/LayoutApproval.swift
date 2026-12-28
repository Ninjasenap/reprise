import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    private enum LayoutApprovalProblem: String, LocalizedError {
        case busy = "Reprise är upptaget. Stäng öppna dialoger och försök igen."
        case screen = "Skärmen kunde inte identifieras. Kontrollera att den är ansluten och försök igen."
        case size = "Layouten passar inte på den här skärmen."
        case full = "Arbetsytan har redan 12 sparade layouter. Välj ett befintligt namn om du vill ersätta en av dem."
        case unchanged = "Layouten är redan sparad och används som standard i arbetsytan."
        case invalid = "Layouten kunde inte förberedas. Inget har sparats."
        var errorDescription: String? { rawValue }
    }

    /// Review a layout for the active workspace and save it only after explicit approval.
    func previewLayout(_ template: ZoneTemplate, on screen: NSScreen, expected: Int64) throws {
        guard desktop != nil, !opening, !modal else { throw LayoutApprovalProblem.busy }
        guard desktop.revision == expected else { throw Desktop.Problem.changed }

        let project = desktop.active
        let options = project.options
        let visit = desktop.visit
        let generation = displayGeneration
        let key = screen.repriseKey
        guard NSScreen.screens.contains(screen) else {
            throw LayoutApprovalProblem.screen
        }
        let frame = screen.frame
        let area = screen.visibleFrame

        guard options.custom != template || !options.saved.contains(template) else {
            throw LayoutApprovalProblem.unchanged
        }
        let existing = options.saved.first { $0.name.lowercased() == template.name.lowercased() }
        guard existing != nil || options.saved.count < 12 else { throw LayoutApprovalProblem.full }
        let replaced: ZoneTemplate? = existing == template ? nil : existing

        guard let preview = LayoutPreview(project: project.id, revision: expected, template: template,
                                          width: area.width, height: area.height) else {
            throw LayoutApprovalProblem.size
        }
        let plan: ConfigurationProposal
        do {
            plan = try desktop.previewConfiguration(preview.proposalData(), only: project.id)
        } catch Desktop.Problem.invalidProposal {
            throw LayoutApprovalProblem.invalid
        }
        // The dialog must describe exactly what the plan would store.
        guard let result = plan.after.projects.first(where: { $0.id == project.id }),
              result.options.custom == template, result.options.saved.contains(template) else {
            throw LayoutApprovalProblem.invalid
        }

        let override = key.flatMap { options.byDisplay[$0] }
        let alert = Self.layoutAlert(template, project: project, replaced: replaced, override: override, area: area.size)
        guard withDialog({ alert.runModal() == .alertFirstButtonReturn }) == true else { return }

        guard desktop != nil, !opening, desktop.revision == expected, desktop.visit == visit,
              desktop.active == project, displayGeneration == generation, NSScreen.screens.contains(screen),
              screen.repriseKey == key, screen.frame == frame, screen.visibleFrame == area else {
            throw Desktop.Problem.changed
        }
        try desktop.confirmCatalogue()
        try desktop.applyConfiguration(plan)
        inform(override == nil ? "Standard sparad · " + template.name
            : "Standard sparad · Skärmen har egen layout")
    }

    static func layoutAlert(_ template: ZoneTemplate, project: ProjectBook.Project,
                            replaced: ZoneTemplate?, override: ZoneTemplate?, area: CGSize) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = replaced == nil ? .informational : .warning
        let name = ConfigurationReview.quotedName(template.name)
        alert.messageText = replaced == nil
            ? "Spara layouten \(name) som standard?"
            : "Ersätt den sparade layouten \(name)?"
        alert.informativeText = Self.approvalText(template, project: project, replaced: replaced,
                                                  override: override)
        alert.accessoryView = LayoutDiagram(template: template, width: area.width, height: area.height)

        let approve = alert.addButton(withTitle: replaced == nil ? "Spara som standard" : "Ersätt och spara")
        let decline = alert.addButton(withTitle: "Avbryt")
        decline.keyEquivalent = "\u{1b}"
        // The request can arrive while the user is typing, so Return must never approve it.
        approve.hasDestructiveAction = replaced != nil
        alert.layout()
        approve.keyEquivalent = ""
        alert.window.defaultButtonCell = nil
        alert.window.initialFirstResponder = decline
        return alert
    }

    private static func approvalText(_ template: ZoneTemplate, project: ProjectBook.Project,
                                     replaced: ZoneTemplate?, override: ZoneTemplate?) -> String {
        let prior = project.template(for: nil)
        let workspace = ConfigurationReview.quotedName(project.name)
        var lines = [
            "Arbetsyta  \(workspace)",
            "Nu  \(layoutDetails(prior))",
            "Ny standard  \(layoutDetails(template))"
        ]
        if let replaced {
            lines.append("Skriver över  \(layoutDetails(replaced))")
        }
        if let custom = project.options.custom, custom != template, !project.options.saved.contains(custom) {
            lines.append("Nuvarande standard är inte sparad separat och ersätts.")
        }
        if let override {
            lines.append("\nDen här skärmen behåller \(layoutDetails(override)). Välj Följ arbetsytans standard i Layout för att använda den nya här.")
        }
        lines.append("\nInga fönster flyttas. Du kan ångra under Konfigurera med AI fram till nästa ändring, byte av arbetsyta eller avslut.")
        return lines.joined(separator: "\n")
    }

    private static func layoutDetails(_ template: ZoneTemplate) -> String {
        let ratios = template.presetLayout == .thirds ? "tre lika breda kolumner"
            : template.widths.map(String.init).joined(separator: "/")
        let rows = template.rows == 1 ? "1 rad" : "2 rader"
        return "\(ConfigurationReview.quotedName(template.name)) · \(ratios) · \(rows)"
    }
}
