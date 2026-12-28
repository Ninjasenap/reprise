import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    /// An Edge process may belong to a reserved project after Reprise restarts.
    /// Check only on an explicit link to a further workspace or a first binding, never while building a menu.
    func toggleWindowBinding(_ candidate: ManagedWindow) throws {
        desktop.linkNotice = { [weak self] in self?.inform($0) }
        guard desktop.needsBindingConsent(candidate) else {
            inform(try desktop.toggleBinding(candidate))
            return
        }
        guard !opening, !modal, candidate.stillFocused() else { throw Desktop.Problem.changed }
        let visit = desktop.visit
        let manual = desktop.manualGeneration
        let revision = desktop.revision
        let display = displayGeneration
        let elsewhere = desktop.sharing(for: candidate) != nil
        guard prompt(
            "Koppla Edge-fönstret till \(desktop.active.name)" + (elsewhere ? " också?" : "?"),
            message: (elsewhere ? "Fönstret hör till en annan arbetsyta. Samma fönster, med samma innehåll och konto, visas på båda.\n\n" : "")
                + "Reprise kontrollerar låsen för arbetsytornas Edge-profiler så att en egen profil inte kopplas till fel arbetsyta. Inga flikar eller webbsidor läses. Ett vanligt Edge-fönster får behålla sin profil.",
            button: "Kontrollera och koppla", cancel: true
        ) != nil else { return }
        // Let the confirmation panel return focus. Never substitute a different window.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.modal, !self.dial.visible, !self.palette.visible else { return }
            self.perform {
                guard !self.opening, self.displayGeneration == display,
                      self.desktop.visit == visit, self.desktop.revision == revision,
                      self.desktop.manualGeneration == manual, self.desktop.needsBindingConsent(candidate)
                else { throw Desktop.Problem.changed }
                self.inform(try self.desktop.toggleBinding(candidate, allowProfileCheck: true))
            }
        }
    }

    /// Only the window selected in the menu can be linked after both approvals.
    func reviewOpenBrowser(_ candidate: ManagedWindow) {
        guard !modal, !dial.visible, !palette.visible else { return }
        guard !opening else { inform("En arbetsyta öppnas redan."); return }
        guard ManagedWindow.trusted else { inform(Desktop.Problem.noPermission.rawValue); return }
        guard desktop.canRecoverBrowser(candidate), candidate.stillFocused() else {
            inform("Välj ett öppet Edge-fönster som inte är kopplat och öppna menyn igen.")
            return
        }

        let project = desktop.active
        let visit = desktop.visit
        let manual = desktop.manualGeneration
        let revision = desktop.revision
        let display = displayGeneration

        let valid: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }
            return !Task.isCancelled && !self.resourceOpening.isCancelling
                && !self.modal && !self.dial.visible && !self.palette.visible
                && self.desktop.active.id == project.id
                && self.desktop.visit == visit
                && self.desktop.manualGeneration == manual
                && self.desktop.revision == revision
                && self.displayGeneration == display
                && ManagedWindow.trusted
        }

        guard prompt(
            "Kontrollera Edge-fönstret för \(project.name)?",
            message: """
            Reprise kontrollerar Edge-processen för det valda fönstret och låset för arbetsytans profilmapp. \
            Reprise läser varken flikar eller sidinnehåll. Du får bekräfta kopplingen i nästa steg.
            """,
            button: "Kontrollera",
            cancel: true
        ) != nil else { return }

        guard !opening, valid() else {
            inform(Desktop.Problem.changed.rawValue)
            return
        }

        resourceOpening.start { [weak self] in
            guard let self else { return }

            // A dialog or an asynchronous check can outlive the reviewed workspace.
            let confirmCurrent: @MainActor () throws -> Void = {
                guard valid() else { throw Desktop.Problem.changed }
                try self.desktop.confirmCatalogue()
            }

            do {
                try confirmCurrent()
                let review = try await self.desktop.browser.reviewOpen(
                    project: project.id,
                    candidate: candidate,
                    stillCurrent: valid
                )

                try confirmCurrent()
                guard self.prompt(
                    "Koppla det valda Edge-fönstret till \(project.name)?",
                    message: """
                    Reprise känner igen Edge-processen och profilmappens lås. Reprise kan inte avgöra om det är samma \
                    fönster, flikar eller konto som tidigare.

                    Inga appar startas. Reprise kommer varken att aktivera, flytta eller fästa fönstret. \
                    Inga sparade länkar skickas till fönstret, inte heller om du hämtar \
                    arbetsytans resurser igen under den här sessionen.
                    """,
                    button: "Koppla fönstret",
                    cancel: true
                ) != nil else {
                    inform("Avbrutet. Inget fönster har kopplats.")
                    return
                }

                try confirmCurrent()
                try await self.desktop.browser.confirmOpen(review, stillCurrent: valid,
                                                           confirmCatalogue: confirmCurrent) { window in
                    guard window.same(as: candidate) else { throw Desktop.Problem.changed }
                    try self.desktop.recoverBrowser(window, project: project.id)
                }
                // The successful link advances manualGeneration.
                inform("Edge-fönstret hör nu till " + project.name)
            } catch {
                guard valid() else {
                    inform("Kontrollen avbröts. Kopplingen kunde inte bekräftas.")
                    return
                }
                // Do not surface profile paths, window titles or underlying system errors.
                let detail: String
                if let problem = error as? Desktop.Problem {
                    detail = problem == .alreadyLinked ? "Edge-fönstret är redan kopplat." : problem.rawValue
                } else {
                    detail = "Reprise måste tidigare ha startat och verifierat Edge för den här arbetsytan."
                        + " Välj profilens enda öppna fönster och försök igen."
                }
                _ = prompt("Edge-fönstret kunde inte kopplas", message: detail, button: "OK")
            }
        }
    }
}
