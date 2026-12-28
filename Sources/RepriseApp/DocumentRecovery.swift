import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    /// Explicit, user-led recovery. It never opens, raises, moves or edits the document.
    func reviewOpenDocument() {
        guard !modal else { return }
        guard !opening else { inform("En arbetsyta öppnas redan."); return }
        let project = desktop.active
        guard let file = project.options.resources.document, file.isFileURL else {
            _ = prompt("Inget Word-dokument är sparat",
                       message: "Lägg först till ett lokalt dokument i arbetsytans resurser.", button: "OK")
            return
        }
        guard ManagedWindow.trusted else { inform(Desktop.Problem.noPermission.rawValue); return }
        let visit = desktop.visit
        let revision = desktop.revision
        let manual = desktop.manualGeneration
        let display = displayGeneration
        let valid: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }
            return !Task.isCancelled && !self.modal && !self.dial.visible && !self.palette.visible &&
                self.desktop.active.id == project.id && self.desktop.visit == visit &&
                self.desktop.revision == revision && self.desktop.manualGeneration == manual &&
                self.displayGeneration == display && ManagedWindow.trusted
        }
        guard prompt("Leta efter det öppna dokumentet?",
                     message: "Reprise letar i Word efter ett redan öppet fönster för dokumentet nedan. Inget öppnas, flyttas eller ändras. Du får bekräfta innan fönstret kopplas till \(project.name).",
                     button: "Leta i Word", cancel: true, document: file.path) != nil else { return }
        guard !opening, valid() else {
            inform("Arbetsytan har ändrats. Inget fönster har kopplats.")
            return
        }
        resourceOpening.start { [weak self] in
            guard let self else { return }
            do {
                try desktop.confirmCatalogue()
                let review = try await WordDocument.reviewOpen(file, stillCurrent: valid)
                guard valid() else { throw Desktop.Problem.changed }
                let pin = NSButton(checkboxWithTitle: "Fäst på alla arbetsytor", target: nil, action: nil)
                pin.state = .off
                guard prompt("Koppla Word-fönstret till \(project.name)?",
                             message: "Ett öppet Word-fönster matchar dokumentet nedan. Reprise kan inte avgöra om det är samma fönster som tidigare. Koppla det bara om du vill använda det här.",
                             button: "Koppla fönster", cancel: true, document: file.path, option: pin) != nil else {
                    inform("Avbrutet. Inget fönster har kopplats.")
                    return
                }
                let pinned = pin.state == .on
                // The dialog may have been open for a long time, so nothing seen before it is trusted.
                guard valid() else { throw Desktop.Problem.changed }
                try desktop.confirmCatalogue()
                let window = try await WordDocument.confirmOpen(review, stillCurrent: valid)
                guard valid() else { throw Desktop.Problem.changed }
                try desktop.confirmCatalogue()
                try desktop.recover(window, document: file, project: project.id, pin: pinned)
                inform(pinned ? "Word-fönstret är kopplat och fäst på alla arbetsytor"
                    : "Word-fönstret hör nu till " + project.name)
            } catch {
                guard valid() else {
                    inform("Kontrollen avbröts. Kopplingen kunde inte bekräftas.")
                    return
                }
                // Only fixed texts are shown because other errors could contain a path.
                let detail = (error as? Desktop.Problem)?.rawValue
                    ?? (error as? WordDocument.Failure)?.rawValue
                    ?? "Kontrollera att dokumentet är öppet i ett eget Word-fönster och försök igen."
                _ = prompt("Word-fönstret kunde inte kopplas", message: detail, button: "OK")
            }
        }
    }
}
