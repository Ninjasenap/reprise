import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    /// Adds the session-only position checkpoint for the active workspace.
    func addPositionMenu(to menu: NSMenu) {
        let id = desktop.active.id
        let name = desktop.active.name
        let display = displayGeneration
        let visit = desktop.visit
        let revision = desktop.revision
        let saved = desktop.savedPositions
        let trusted = ManagedWindow.trusted
        let ready = trusted && !opening && !modal
        let section = submenu("Fönsterlägen", in: menu)

        let status: String
        if !trusted {
            status = "Fönsterstyrning saknar åtkomst"
        } else if opening {
            status = "Vänta tills öppningen är klar"
        } else if let saved {
            status = "Sparat · " + positionSummary(saved.count, saved.displayCount)
        } else {
            status = "Inga sparade lägen"
        }
        add(status, to: section) { _ in }.isEnabled = false
        section.addItem(.separator())

        // Compare the checkpoint shown in the menu again after the modal review.
        @MainActor func check(_ owner: AppDelegate, needsAccess: Bool = true) throws {
            guard !owner.opening, !owner.modal, owner.desktop.active.id == id,
                  owner.desktop.visit == visit, owner.desktop.revision == revision,
                  owner.desktop.savedPositions == saved, owner.displayGeneration == display,
                  NSEvent.pressedMouseButtons & 1 == 0
            else { throw Desktop.Problem.changed }
            guard !needsAccess || ManagedWindow.trusted else { throw Desktop.Problem.noPermission }
        }

        add("Spara…", to: section) { owner in
            try check(owner)
            let replacing = saved != nil
            let plan = try owner.desktop.previewPositions(saving: true)
            var message = owner.positionSummary(plan.count, plan.displayCount)
                + " på arbetsytan \(name). Lägena sparas tills Reprise avslutas."
                + "\n\nBara synliga, kopplade fönster som ryms helt på en skärm ingår."
                + " Fästa och minimerade fönster undantas."
            if replacing { message += "\n\nDe tidigare sparade lägena ersätts." }
            guard owner.prompt(replacing ? "Ersätt sparade fönsterlägen?" : "Spara fönsterlägen?",
                               message: message, button: replacing ? "Ersätt" : "Spara",
                               cancel: true, destructive: replacing) != nil else { return }
            try check(owner)
            try owner.desktop.commitPositions(plan)
            owner.inform("Fönsterlägena är sparade.")
        }.isEnabled = ready

        add("Återställ…", to: section) { owner in
            try check(owner)
            let plan = try owner.desktop.previewPositions(saving: false)
            let unchanged = plan.count - plan.changedCount
            let counts = owner.positionSummary(plan.count, plan.displayCount)
                + " på arbetsytan \(name). \(plan.changedCount) ändras och \(unchanged) ligger redan rätt."
            guard plan.changedCount > 0 else {
                _ = owner.prompt("Fönsterlägena stämmer redan", message: counts, button: "OK")
                return
            }
            // Shortcuts are configurable, so point to the menu command instead of a key.
            let undo = "Välj Ångra placering i menyn för att ångra."
            let message = counts + "\n\nSamma kopplade fönster måste vara synliga. De använda skärmarna"
                + " måste ha lika stor arbetsyta som vid sparandet. Inga fönster öppnas. " + undo
            guard owner.prompt("Återställ fönsterlägen?", message: message, button: "Återställ",
                               cancel: true) != nil else { return }
            try check(owner)
            try owner.desktop.commitPositions(plan)
            owner.inform("Fönsterlägena är återställda. " + undo)
        }.isEnabled = ready && saved != nil

        add("Glöm…", to: section) { owner in
            try check(owner, needsAccess: false)
            guard saved != nil else { throw Desktop.Problem.changed }
            guard owner.prompt("Glöm sparade fönsterlägen?",
                               message: "De sparade lägena för \(name) tas bort. Fönstren flyttas inte.",
                               button: "Glöm", cancel: true, destructive: true) != nil else { return }
            try check(owner, needsAccess: false)
            owner.desktop.forgetPositions()
            owner.inform("Fönsterlägena är borttagna.")
        }.isEnabled = !opening && !modal && saved != nil

        if let report = desktop.lastSwitch {
            section.addItem(.separator())
            add(report.menuTitle, to: section) { owner in
                guard !owner.opening, !owner.modal, owner.desktop.lastSwitch == report else {
                    throw Desktop.Problem.changed
                }
                _ = owner.prompt("Senaste arbetsytebytet", message: report.details, button: "OK")
            }.isEnabled = !opening && !modal
        }
        let log = automaticLinks.log
        add("Automatisk koppling, utfall…", to: section) { owner in
            _ = owner.prompt("Automatisk koppling sedan start", message: log.report, button: "OK")
        }.isEnabled = !opening && !modal
    }

    private func positionSummary(_ windows: Int, _ displays: Int) -> String {
        "\(windows) fönster på \(displays) \(displays == 1 ? "skärm" : "skärmar")"
    }
}
