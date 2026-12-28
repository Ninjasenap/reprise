import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    private enum LayoutApprovalProblem: String, LocalizedError {
        case busy = "Reprise är upptaget. Stäng öppna dialoger och försök igen."
        case screen = "Skärmen kunde inte identifieras. Kontrollera att den är ansluten och försök igen."
        case size = "Layouten passar inte på den här skärmen."
        case full = "Arbetsytan har redan 12 sparade layouter. Välj ett befintligt namn om du vill ersätta en av dem."
        case displayFull = "Arbetsytan har redan egna layouter för 8 skärmar. Välj Följ arbetsytans standard i Layout på en av dem och försök igen."
        case unchanged = "Layouten är redan sparad och används som standard i arbetsytan."
        case unchangedDisplay = "Layouten är redan sparad och används på den här skärmen."
        case unchangedSaved = "Layouten finns redan bland arbetsytans sparade layouter. Inget har ändrats."
        case invalid = "Layouten kunde inte förberedas. Inget har sparats."
        var errorDescription: String? { rawValue }
    }

    /// Review a layout for the active workspace, only its current display, or only its
    /// saved list, and save it only after explicit approval.
    func previewLayout(_ request: LayoutCommand.Request, on screen: NSScreen, expected: Int64) throws {
        guard desktop != nil, !opening, !modal else { throw LayoutApprovalProblem.busy }
        guard desktop.revision == expected else { throw Desktop.Problem.changed }

        let template = request.template
        let saveOnly = request.saveOnly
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

        // An explicit display request must never fall back to the workspace default.
        let display: ConfigurationDisplay?
        if request.currentDisplay {
            guard let captured = ConfigurationDisplay.capture(screen, generation: generation),
                  captured.id.uuidString == key, captured.area == area, captured.frame == frame else {
                throw LayoutApprovalProblem.screen
            }
            try captured.verify(generation: generation)
            display = captured
        } else {
            display = nil
        }
        let displayKey = display?.id.uuidString
        let override = key.flatMap { options.byDisplay[$0] }

        if saveOnly {
            // Only the list matters here, whether or not the layout is in use.
            guard !options.saved.contains(template) else { throw LayoutApprovalProblem.unchangedSaved }
        } else {
            let current = display == nil ? options.custom : override
            guard current != template || !options.saved.contains(template) else {
                throw display == nil ? LayoutApprovalProblem.unchanged : LayoutApprovalProblem.unchangedDisplay
            }
        }
        let existing = options.saved.first { $0.name.lowercased() == template.name.lowercased() }
        guard existing != nil || options.saved.count < 12 else { throw LayoutApprovalProblem.full }
        guard display == nil || override != nil || options.byDisplay.count < 8 else {
            throw LayoutApprovalProblem.displayFull
        }
        let replaced: ZoneTemplate? = existing == template ? nil : existing

        guard let preview = LayoutPreview(project: project.id, revision: expected, template: template,
                                          width: area.width, height: area.height,
                                          currentDisplay: request.currentDisplay,
                                          saveOnly: saveOnly) else {
            throw LayoutApprovalProblem.size
        }
        let plan: ConfigurationProposal
        do {
            plan = try desktop.previewConfiguration(preview.proposalData(), only: project.id,
                                                    currentDisplay: display?.id)
        } catch Desktop.Problem.invalidProposal {
            throw LayoutApprovalProblem.invalid
        }
        // Reconstruct the exact catalogue change allowed by the user's command.
        var intended = desktop.book
        var intendedOptions = options
        if saveOnly {
            intendedOptions.saved.removeAll { $0.name.lowercased() == template.name.lowercased() }
            intendedOptions.saved.insert(template, at: 0)
        } else {
            try intendedOptions.setTemplate(template, display: displayKey)
        }
        try intended.setOptions(intendedOptions, for: project.id)
        guard plan.revision == expected, plan.before == desktop.book, plan.boundDisplay == display?.id,
              plan.after == intended else { throw LayoutApprovalProblem.invalid }

        let alert = saveOnly
            ? Self.savedTemplateAlert(template, project: project, replaced: replaced, area: area.size)
            : Self.layoutAlert(template, project: project, replaced: replaced, override: override,
                               area: area.size, displayName: display?.name)
        guard withDialog({ alert.runModal() == .alertFirstButtonReturn }) == true else { return }

        guard desktop != nil, !opening, desktop.revision == expected, desktop.visit == visit,
              desktop.active == project, displayGeneration == generation, NSScreen.screens.contains(screen),
              screen.repriseKey == key, screen.frame == frame, screen.visibleFrame == area else {
            throw Desktop.Problem.changed
        }
        try desktop.confirmCatalogue()
        try display?.verify(generation: displayGeneration)
        try desktop.applyConfiguration(plan, verifiedDisplay: display?.id)
        if saveOnly {
            inform("Sparad i listan · " + template.name)
        } else if display != nil {
            inform("Sparad för skärmen · " + template.name)
        } else {
            inform(override == nil ? "Standard sparad · " + template.name
                : "Standard sparad · Skärmen har egen layout")
        }
    }

    static func layoutAlert(_ template: ZoneTemplate, project: ProjectBook.Project,
                            replaced: ZoneTemplate?, override: ZoneTemplate?, area: CGSize,
                            displayName: String? = nil) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = replaced == nil ? .informational : .warning
        let name = ConfigurationReview.quotedName(template.name)
        let approveTitle: String
        if let displayName {
            alert.messageText = replaced == nil
                ? "Spara layouten \(name) för den här skärmen?"
                : "Ersätt den sparade layouten \(name) för den här skärmen?"
            alert.informativeText = Self.displayApprovalText(template, project: project, replaced: replaced,
                                                             override: override, displayName: displayName)
            approveTitle = replaced == nil ? "Spara för skärmen" : "Ersätt och spara för skärmen"
        } else {
            alert.messageText = replaced == nil
                ? "Spara layouten \(name) som standard?"
                : "Ersätt den sparade layouten \(name)?"
            alert.informativeText = Self.approvalText(template, project: project, replaced: replaced,
                                                      override: override)
            approveTitle = replaced == nil ? "Spara som standard" : "Ersätt och spara"
        }
        return finishLayoutAlert(alert, template: template, area: area, replacing: replaced != nil,
                                 title: approveTitle)
    }

    static func finishLayoutAlert(_ alert: NSAlert, template: ZoneTemplate, area: CGSize,
                                  replacing: Bool, title: String) -> NSAlert {
        alert.accessoryView = LayoutDiagram(template: template, width: area.width, height: area.height)
        let approve = alert.addButton(withTitle: title)
        let decline = alert.addButton(withTitle: "Avbryt")
        decline.keyEquivalent = "\u{1b}"
        // The request can arrive while the user is typing, so Return must never approve it.
        approve.hasDestructiveAction = replacing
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

    private static func displayApprovalText(_ template: ZoneTemplate, project: ProjectBook.Project,
                                            replaced: ZoneTemplate?, override: ZoneTemplate?,
                                            displayName: String) -> String {
        let prior = override ?? project.template(for: nil)
        var lines = [
            "Endast skärmen  \(ConfigurationReview.quotedName(displayName))",
            "Arbetsyta  \(ConfigurationReview.quotedName(project.name))",
            "Nu på skärmen  \(layoutDetails(prior))",
            "Ny på skärmen  \(layoutDetails(template))"
        ]
        if let replaced {
            lines.append("Skriver över  \(layoutDetails(replaced))")
        }
        if let override, override != template, override.presetLayout == nil,
           !project.options.saved.contains(override) {
            lines.append("Skärmens nuvarande layout är inte sparad separat och ersätts.")
        }
        if replaced == nil {
            lines.append("\nLayouten sparas i arbetsytans gemensamma lista.")
        } else {
            lines.append("\nDen sparade layouten med samma namn ersätts i arbetsytans gemensamma lista.")
        }
        lines.append("Arbetsytans standard och andra skärmars layouter ändras inte.")
        lines.append("\nInga fönster flyttas. Ångra under Konfigurera med AI före nästa ändring, byte av arbetsyta eller avslut.")
        return lines.joined(separator: "\n")
    }

    static func layoutDetails(_ template: ZoneTemplate) -> String {
        let ratios = template.presetLayout == .thirds ? "tre lika breda kolumner"
            : template.widths.map(String.init).joined(separator: "/")
        let rows = template.rows == 1 ? "1 rad" : "2 rader"
        return "\(ConfigurationReview.quotedName(template.name)) · \(ratios) · \(rows)"
    }
}
