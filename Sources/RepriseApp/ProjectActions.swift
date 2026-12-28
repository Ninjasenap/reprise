import AppKit
import RepriseCore
import RepriseMac
import UniformTypeIdentifiers

extension AppDelegate {
    func recall(initial: String = "") {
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
        let visit = desktop.visit
        let generation = displayGeneration
        palette.show(items: desktop.items(display: screen.repriseKey, refresh: false),
                     screen: screen, initial: initial, layout: { [weak self] template in
            Task { @MainActor [weak self] in
                guard let self, !self.palette.visible, !self.dial.visible, !self.modal else { return }
                self.perform {
                    guard self.desktop.visit == visit, self.displayGeneration == generation else {
                        throw Desktop.Problem.changed
                    }
                    try self.previewLayout(template, on: screen, expected: revision)
                }
            }
        }) { [weak self] request in
            // Leave AppKit's field editor and the hotkey callback before starting any modal preview.
            Task { @MainActor [weak self] in
                guard let self, !self.palette.visible, !self.dial.visible, !self.modal else { return }
                self.perform { try self.previewRecall(request, screen: screen, expected: revision) }
            }
        }
    }

    private func previewRecall(_ request: String, screen: NSScreen, expected: Int64) throws {
        guard desktop.revision == expected, !opening else { throw Desktop.Problem.changed }
        let generation = displayGeneration
        let candidates = LocalRecall.candidates(request, in: desktop.book)
        let choices = RecallChoice.choices(candidates, in: desktop.book)
        guard !choices.isEmpty else {
            if prompt("Vilken arbetsyta vill du ta fram?",
                      message: "Kontrollera namnet och layouten. Du kan till exempel skriva Studio 26/37/37.",
                      button: "Sök igen", cancel: true) != nil { recall() }
            return
        }
        let key = screen.repriseKey
        let area = screen.visibleFrame
        let decision = try withDialogSequence {
            try decideRecall(choices, screen: screen, generation: generation, expected: expected)
        }
        guard let decision else { return }
        func sameDisplay() -> Bool {
            displayGeneration == generation && NSScreen.screens.contains(screen)
                && screen.repriseKey == key && screen.visibleFrame == area
        }
        guard desktop.revision == expected, !opening, sameDisplay() else { throw Desktop.Problem.changed }
        try desktop.confirmCatalogue()
        try executeRecall(decision, screen: screen, sameDisplay: sameDisplay)
    }

    private struct RecallDecision {
        let target: DialItem
        let placement: RecallPlacement
        let layout: ZoneTemplate?
        let openResources: Bool
        let missingWindows: Bool
    }

    private func decideRecall(_ choices: [RecallChoice], screen: NSScreen, generation: UInt64,
                              expected: Int64) throws -> RecallDecision? {
        guard let plan = choices.count == 1 ? choices.first?.plan : clarifyRecall(choices) else { return nil }
        guard desktop.revision == expected, !opening, displayGeneration == generation,
              NSScreen.screens.contains(screen),
              let target = desktop.items(display: screen.repriseKey).first(where: { $0.id == plan.target })
        else { throw Desktop.Problem.changed }
        let resources = target.project.options.resources
        let key = screen.repriseKey
        let placement = RecallPlacement(project: target.project, display: key, explicit: plan.template)
        let list = target.apps.isEmpty ? "Inga kopplade fönster" : target.apps.joined(separator: ", ")
        let available = ManagedWindow.trusted
        let summary = resources.hasContent && available ? ResourceRecall.describe(resources) : nil
        var openResources = resources.hasContent && available
        let missing = !available && (plan.template != nil || resources.hasContent)
        let canArrange = available && (resources.hasContent || !target.apps.isEmpty)
        let arrange = NSButton(checkboxWithTitle: "Ordna kopplade fönster på den här skärmen", target: nil, action: nil)
        arrange.state = placement.isExplicit ? .on : .off
        let detail = missing ? "Fönsterstyrning saknas. Bara arbetsytan kan bytas."
            : canArrange ? placement.summary : "Behåll fönstrens placering"
        let alternate = openResources ? "Byt utan att öppna" : nil
        guard prompt(target.project.name, message: list + "\n\n" + detail,
                     button: openResources ? "Byt och öppna" : "Byt arbetsyta",
                     cancel: true, document: summary, alternative: alternate,
                     onAlternative: { openResources = false }, option: canArrange ? arrange : nil) != nil else { return nil }
        let layout = canArrange && arrange.state == .on ? placement.template : nil
        return RecallDecision(target: target, placement: placement, layout: layout,
                              openResources: openResources, missingWindows: available && placement.isExplicit && !canArrange)
    }

    private func executeRecall(_ decision: RecallDecision, screen: NSScreen,
                               sameDisplay: @escaping @MainActor () -> Bool) throws {
        let target = decision.target
        let resources = target.project.options.resources
        let placement = decision.placement
        let layout = decision.layout
        let openResources = decision.openResources
        if (openResources || layout != nil) && !ManagedWindow.trusted { throw Desktop.Problem.noPermission }
        try switchTo(target.id)
        guard openResources else {
            if let layout, !target.apps.isEmpty {
                guard sameDisplay(), NSEvent.pressedMouseButtons & 1 == 0 else { throw Desktop.Problem.changed }
                try desktop.arrange(on: screen, template: layout)
                inform("Ordnat · " + placement.summary)
            } else if layout != nil || decision.missingWindows {
                inform("Inga kopplade fönster att ordna. Koppla med Hyper + W.")
            }
            return
        }
        let visit = desktop.visit
        let revision = desktop.revision
        let preview = placementContext()
        resourceOpening.start { [weak self] in
            guard let self else { return }
            let valid: @MainActor () -> Bool = {
                !Task.isCancelled && !self.modal && !self.dial.visible && !self.palette.visible && self.desktop.visit == visit &&
                self.desktop.active.id == target.id && self.desktop.revision == revision &&
                sameDisplay() && ManagedWindow.trusted
            }
            do {
                let status = try await ResourceRecall.run(resources: resources, desktop: desktop, stillCurrent: valid)
                guard valid() else { throw Desktop.Problem.changed }
                if let layout {
                    guard placementContext().permitsPlacement(after: preview) else {
                        inform("Placeringen hoppades över för att skydda dina ändringar. " + status)
                        return
                    }
                    try desktop.arrange(on: screen, template: layout)
                    inform("Ordnat · " + placement.summary + ". " + status)
                } else { inform(status) }
            } catch {
                guard valid() else { inform("Öppningen avbröts. Kontrollera redan öppnade fönster."); return }
                let detail = (error as? LocalizedError)?.errorDescription ?? "Kontrollera aktuella fönster."
                _ = prompt("Kontrollera projektets resurser", message: detail, button: "OK")
            }
        }
    }

    private func placementContext() -> RecallPlacement.Context {
        .init(drag: drag.dragGeneration, manual: desktop.manualGeneration, display: displayGeneration,
              monitoring: drag.monitoring, buttonDown: NSEvent.pressedMouseButtons & 1 != 0)
    }

    func openBrowser() {
        guard !opening, !modal else { return }
        let id = desktop.active.id
        let visit = desktop.visit
        let revision = desktop.revision
        let generation = displayGeneration
        guard prompt("Öppna Edge för \(desktop.active.name)?",
                     message: "Edge sparar historik, inloggningar och andra webbdata i en egen profilmapp. Den finns kvar när arbetsytan tas bort. En separat profil garanterar inte ett separat konto.",
                     button: "Öppna Edge", cancel: true) != nil, desktop.active.id == id else { return }
        resourceOpening.start { [weak self] in
            guard let self else { return }
            let valid: @MainActor () -> Bool = {
                !Task.isCancelled && !self.modal && !self.dial.visible && !self.palette.visible &&
                self.desktop.active.id == id && self.desktop.visit == visit &&
                self.desktop.revision == revision && self.displayGeneration == generation
            }
            do {
                let window = try await desktop.browser.open(project: id, stillCurrent: valid)
                guard valid() else {
                    inform("Arbetsytan ändrades. Kontrollera Edge.")
                    return
                }
                try desktop.bindProjectWindow(window, to: id)
                inform("Edge · " + desktop.active.name)
            } catch {
                if !valid() { inform("Öppningen avbröts. Kontrollera Edge i Dock.") }
                else { _ = prompt("Kontrollera Edge", message: error.localizedDescription, button: "OK") }
            }
        }
    }

    func newDocument() throws {
        guard !opening, ManagedWindow.trusted else { throw Desktop.Problem.noPermission }
        let project = desktop.active
        let visit = desktop.visit
        let revision = desktop.revision
        let generation = displayGeneration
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
        guard !opening, visit == desktop.visit, revision == desktop.revision,
              generation == displayGeneration, ManagedWindow.trusted else { throw Desktop.Problem.changed }
        guard !desktop.book.projects.contains(where: {
            $0.id != project.id && $0.options.resources.document == file
        }) else { throw Desktop.Problem.wrongOwner }
        try WordDocument.createBlank(at: file)
        resourceOpening.start { [weak self] in
            guard let self else { return }
            let valid: @MainActor () -> Bool = {
                !Task.isCancelled && !self.modal && !self.dial.visible && !self.palette.visible && self.desktop.visit == visit &&
                self.desktop.revision == revision && self.displayGeneration == generation &&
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
