import AppKit

extension AppDelegate {
    /// Show the exact export, then copy it only after explicit approval.
    func copyLayoutPreview(_ export: LayoutPreviewExport) throws {
        try export.review(verify: {
            guard !self.opening, !self.modal, !self.zonePicker.active, !self.dial.visible,
                  !self.palette.visible else { throw Desktop.Problem.changed }
            try self.desktop.confirmCatalogue()
            let connected = NSScreen.screens.compactMap {
                ConfigurationDisplay.capture($0, generation: self.displayGeneration)
            }
            guard export.display.matches(connected) else { throw Desktop.Problem.displayChanged }
            guard export.matches(project: self.desktop.active.id, revision: self.desktop.revision,
                                 visit: self.desktop.visit, connected: connected)
            else { throw Desktop.Problem.changed }
        }, approve: { text in
            let project = ConfigurationReview.quotedName(self.desktop.active.name)
            let screen = ConfigurationReview.quotedName(export.display.name)
            let message = """
            Arbetsytan \(project) på skärmen \(screen). Namnen visas bara här.

            Texten innehåller arbetsytans ID, revision, skärmens användbara mått i punkter och ett exempel för 26/37/37. Reprise skickar inget till en AI.

            Andra appar, urklippshistorik och andra enheter kan spara texten.
            """
            return self.prompt("Kopiera layoutunderlag?", message: message, button: "Kopiera",
                               cancel: true, document: text) != nil
        }, copy: { text in
            try self.copyApprovedText(text)
            self.inform("Layoutunderlaget har kopierats. Inga inställningar ändrades.", .done)
        })
    }
}

extension LayoutPreviewExport {
    /// Verify the same immutable bytes before the local review and before the handoff.
    @MainActor
    func review(verify: () throws -> Void, approve: (String) -> Bool,
                copy: (String) throws -> Void) throws {
        try verify()
        guard approve(text) else { return }
        try verify()
        try copy(text)
    }
}
