import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    /// Explicit, user-led capture of the document reference in an already linked Word window.
    /// It never opens, raises, moves or edits the document, and reads nothing from it before consent.
    func rememberLinkedWord(_ window: ManagedWindow) throws {
        guard !modal else { return }
        guard !opening else { inform("En arbetsyta öppnas redan.", .failure); return }
        guard ManagedWindow.trusted else { throw Desktop.Problem.noPermission }

        let project = desktop.active
        let visit = desktop.visit
        let revision = desktop.revision
        let manual = desktop.manualGeneration
        let display = displayGeneration

        // Holds even after our own save, which may advance the revision.
        let inPlace: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }
            return !Task.isCancelled && !self.modal && !self.dial.visible &&
                !self.palette.visible && !self.zonePicker.active &&
                self.desktop.active.id == project.id && self.desktop.visit == visit &&
                self.displayGeneration == display && ManagedWindow.trusted
        }
        let valid: @MainActor () -> Bool = { [weak self] in
            guard let self, inPlace() else { return false }
            return self.desktop.revision == revision && self.desktop.manualGeneration == manual &&
                self.desktop.canRememberWord(window)
        }
        // Focus is only required until the first dialog opens.
        let ready: @MainActor () -> Bool = {
            guard valid(), window.stillFocused() else { return false }
            return valid()
        }
        guard ready() else { throw Desktop.Problem.changed }

        let started = resourceOpening.startWithFollowUp { [weak self] in
            guard let self else { return nil }
            do {
                let outcome = try await LinkedWordCapture.run(
                    desktop: self.desktop,
                    generation: display,
                    current: valid,
                    consent: {
                        let alert = LinkedWordPrompt.consent(project: project.name)
                        guard ready() else { throw Desktop.Problem.changed }
                        return self.withDialog({ alert.runModal() == .alertFirstButtonReturn }) == true
                    },
                    inspect: {
                        try await WordDocument.reviewLinked(window, stillCurrent: valid)
                    },
                    approve: { previous, proposed in
                        let alert = LinkedWordPrompt.save(
                            project: project.name, previous: previous, proposed: proposed)
                        guard valid() else { throw Desktop.Problem.changed }
                        return self.withDialog({ alert.runModal() == .alertFirstButtonReturn }) == true
                    },
                    confirm: { review in
                        let found = try await WordDocument.confirmOpen(review, stillCurrent: valid)
                        return valid() && window.same(as: found)
                    },
                    validateFile: { try $0.validateFile() }
                )
                switch outcome {
                case .cancelled:
                    return nil
                case .unchanged:
                    if valid() { self.inform("Länken till Word-dokumentet är redan sparad i arbetsytan.", .done) }
                    return nil
                case .saved:
                    if inPlace() { self.inform("Länken till Word-dokumentet är sparad i arbetsytan.", .done) }
                    return nil
                case .unconfirmed:
                    self.inform("Sparandet är osäkert. Kontrollera \(ResourcesEditor.title) under Inställningar › Arbetsytor "
                        + "innan du försöker igen.", .warning)
                    return nil
                case .visit(let plan):
                    // Runs once the slot is free, so the switch is not blocked by this operation.
                    return { [weak self] in self?.offerLinkedVisit(plan, valid: valid) }
                }
            } catch {
                guard inPlace() else { return nil }
                self.showLinkedWordFailure(error, title: "Länken kunde inte sparas")
                return nil
            }
        }
        if !started { inform("En arbetsyta öppnas redan.", .failure) }
    }

    private func offerLinkedVisit(_ plan: DocumentVisit, valid: @MainActor () -> Bool) {
        guard !opening, valid() else { return }
        do {
            try desktop.confirmCatalogue()
            let alert = DocumentVisitPrompt.alert(name: plan.name, editing: false)
            guard valid() else { return }
            guard withDialog({ alert.runModal() == .alertSecondButtonReturn }) == true else { return }
            // Recheck the originating link and the other workspace after approval.
            guard !opening, valid() else { return }
            try desktop.confirmCatalogue()
            guard valid() else { return }
            try visitOwner(plan)
        } catch {
            guard valid() else { return }
            showLinkedWordFailure(error, title: "Arbetsytan kunde inte bytas")
        }
    }

    private func showLinkedWordFailure(_ error: any Error, title: String) {
        // Only fixed texts are shown because other errors could contain a path.
        let detail = (error as? Desktop.Problem)?.rawValue
            ?? (error as? WordDocument.Failure)?.rawValue
            ?? "Kontrollera att dokumentet är sparat lokalt och öppet i det kopplade Word-fönstret och försök igen."
        show(.titled(title, detail))
    }
}
