import AppKit
import RepriseCore
import RepriseMac
import UniformTypeIdentifiers

extension AppDelegate {
    func recall() {
        if palette.visible { palette.cancel(); return }
        guard !modal else { return }
        guard !opening else { inform("En arbetsyta öppnas redan."); return }
        // An unresponsive foreground app must not hold up the first keystroke.
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main else { return }
        drag.cancel()
        dial.cancel()
        notice.hide()
        let revision = desktop.revision
        palette.show(items: desktop.items(display: screen.repriseKey, refresh: false), screen: screen) { [weak self] request in
            // Leave AppKit's field editor and the hotkey callback before starting any modal preview.
            Task { @MainActor [weak self] in
                guard let self, !self.palette.visible, !self.dial.visible, !self.modal else { return }
                self.perform { try self.previewRecall(request, screen: screen, expected: revision) }
            }
        }
    }

    private func previewRecall(_ request: String, screen: NSScreen, expected: Int64) throws {
        guard desktop.revision == expected, !opening else { throw Desktop.Problem.changed }
        guard let plan = LocalRecall.parse(request, in: desktop.book),
              let target = desktop.items(display: screen.repriseKey).first(where: { $0.id == plan.target }) else {
            _ = prompt("Okänd eller tvetydig arbetsyta", message: "Välj arbetsytan i Krans.", button: "OK")
            return
        }
        let resources = target.project.options.resources
        let placement = plan.template.map { "Ordna en gång på aktuell skärm · " + $0.name } ?? "Behåll fönstrens placering"
        let list = target.apps.isEmpty ? "Inga kopplade fönster" : target.apps.joined(separator: ", ")
        let available = ManagedWindow.trusted
        let summary = resources.hasContent && available ? ResourceRecall.describe(resources) : nil
        var openResources = resources.hasContent && available
        let missing = !available && (plan.template != nil || resources.hasContent)
        let detail = missing ? "Fönsterstyrning saknas. Bara arbetsytan kan bytas." : placement
        let alternate = openResources ? "Byt utan att öppna" : nil
        guard prompt(target.project.name, message: list + "\n\n" + detail,
                     button: openResources ? "Byt och öppna" : "Byt arbetsyta",
                     cancel: true, document: summary, alternative: alternate,
                     onAlternative: { openResources = false }) != nil else { return }
        guard desktop.revision == expected, !opening, NSScreen.screens.contains(screen) else {
            throw Desktop.Problem.changed
        }
        if openResources && !ManagedWindow.trusted { throw Desktop.Problem.noPermission }
        try switchTo(target.id)
        guard openResources else {
            if available, let layout = plan.template, !target.apps.isEmpty {
                try desktop.arrange(on: screen, template: layout)
            } else if available && plan.template != nil {
                inform("Inga kopplade fönster att ordna. Koppla med Hyper + W.")
            }
            return
        }
        let visit = desktop.visit
        let revision = desktop.revision
        opening = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.opening = false }
            let valid: @MainActor () -> Bool = {
                !self.modal && !self.dial.visible && !self.palette.visible && self.desktop.visit == visit &&
                self.desktop.active.id == target.id && self.desktop.revision == revision &&
                NSScreen.screens.contains(screen) && ManagedWindow.trusted
            }
            do {
                let status = try await ResourceRecall.run(resources: resources, desktop: desktop, stillCurrent: valid)
                guard valid() else { throw Desktop.Problem.changed }
                if let layout = plan.template { try desktop.arrange(on: screen, template: layout) }
                inform(status)
            } catch {
                guard valid() else { inform("Öppningen avbröts. Kontrollera redan öppnade fönster."); return }
                let detail = (error as? LocalizedError)?.errorDescription ?? "Kontrollera aktuella fönster."
                _ = prompt("Kontrollera projektets resurser", message: detail, button: "OK")
            }
        }
    }

    func openBrowser() {
        guard !opening, !modal else { return }
        let id = desktop.active.id
        let visit = desktop.visit
        guard prompt("Öppna Edge för \(desktop.active.name)?",
                     message: "Edge sparar historik, inloggningar och andra webbdata i en egen profilmapp. Den finns kvar när arbetsytan tas bort. En separat profil garanterar inte ett separat konto.",
                     button: "Öppna Edge", cancel: true) != nil, desktop.active.id == id else { return }
        opening = true
        Task { [weak self] in
            guard let self else { return }
            defer { opening = false }
            do {
                let window = try await desktop.browser.open(project: id)
                guard !modal, !dial.visible, !palette.visible, desktop.active.id == id, desktop.visit == visit else {
                    inform("Arbetsytan ändrades. Kontrollera Edge.")
                    return
                }
                try desktop.bindProjectWindow(window, to: id)
                inform("Edge · " + desktop.active.name)
            } catch {
                if modal || dial.visible || palette.visible || desktop.visit != visit { inform("Kontrollera Edge i Dock") }
                else { _ = prompt("Kontrollera Edge", message: error.localizedDescription, button: "OK") }
            }
        }
    }

    func newDocument() throws {
        guard !opening, ManagedWindow.trusted else { throw Desktop.Problem.noPermission }
        let project = desktop.active
        let visit = desktop.visit
        let file = withDialog { () -> URL? in
            let panel = NSSavePanel()
            panel.title = "Nytt Word-dokument i " + project.name
            panel.prompt = "Skapa och öppna"
            panel.message = "Välj ett nytt namn i en egen lokal mapp. Reprise öppnar filen i Word och kopplar fönstret här. Befintliga filer ersätts aldrig."
            panel.nameFieldStringValue = "Nytt dokument.docx"
            panel.allowedContentTypes = [UTType(filenameExtension: "docx")].compactMap { $0 }
            panel.isExtensionHidden = false
            return panel.runModal() == .OK ? panel.url : nil
        }
        guard let file else { return }
        guard visit == desktop.visit, ManagedWindow.trusted else { throw Desktop.Problem.changed }
        guard !desktop.book.projects.contains(where: {
            $0.id != project.id && $0.options.resources.document == file
        }) else { throw Desktop.Problem.wrongOwner }
        try WordDocument.createBlank(at: file)
        opening = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.opening = false }
            let valid: @MainActor () -> Bool = {
                !self.modal && !self.dial.visible && !self.palette.visible && self.desktop.visit == visit &&
                self.desktop.active.id == project.id && ManagedWindow.trusted
            }
            do {
                let window = try await WordDocument.open(file, stillCurrent: valid)
                guard valid() else { throw Desktop.Problem.changed }
                try desktop.bindProjectWindow(window, to: project.id)
                inform("Word-fönstret hör nu till " + project.name)
            } catch {
                inform("Dokumentet har sparats. Kopplingen till Word kunde inte bekräftas.")
            }
        }
    }

    func editResources() throws {
        let project = desktop.active
        guard !opening, let result = withDialog({ ResourcesEditor.run(initial: project.options.resources) })
        else { return }
        if let file = result.document, desktop.book.projects.contains(where: {
            $0.id != project.id && $0.options.resources.document == file
        }) {
            _ = prompt("Dokumentet är redan kopplat", message: "Öppna arbetsytan där dokumentet finns.", button: "OK")
            return
        }
        try desktop.configure(project.id) { $0.resources = result }
        inform("Sparat lokalt · Sök arbetsytan med Hyper + E för att öppna")
    }
}
