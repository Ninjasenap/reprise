import AppKit
import RepriseCore
import RepriseMac

/// Texts that name the workspace's resources. The settings entry they point to gives its own name.
@MainActor
enum ResourceTexts {
    static let check = "Kontrollera arbetsytans resurser"
    static let unconfirmedPath
        = "Word-fönstret kopplades. Kontrollera sökvägen under \(ResourcesEditor.title) i inställningarna."
}

extension AppDelegate {
    func recall(initial: String = "", on requestedScreen: NSScreen? = nil) {
        zonePicker.cancel()
        if palette.visible { palette.cancel(); return }
        guard !modal else { return }
        guard !opening else { inform("En arbetsyta öppnas redan.", .failure); return }
        // An unresponsive foreground app must not hold up the first keystroke.
        guard let screen = requestedScreen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                ?? NSScreen.main, NSScreen.screens.contains(screen) else {
            inform("Skärmen har ändrats. Öppna sökningen igen.", .failure)
            return
        }
        drag.cancel()
        dial.cancel()
        notice.hide()
        let revision = desktop.revision
        let visit = desktop.visit
        let generation = displayGeneration
        palette.show(items: desktop.items(display: screen.repriseKey, refresh: false),
                     screen: screen, initial: initial, temporary: oneTimeLayout(on: screen),
                     direct: { [weak self] in self?.directRecall($0) != nil },
                     layout: { [weak self] request in
            Task { @MainActor [weak self] in
                guard let self, !self.palette.visible, !self.dial.visible, !self.modal else { return }
                self.perform {
                    guard self.desktop.visit == visit, self.displayGeneration == generation else {
                        throw Desktop.Problem.changed
                    }
                    try self.previewLayout(request, on: screen, expected: revision)
                }
            }
        }) { [weak self] request in
            // Leave AppKit's field editor and the hotkey callback before starting any modal preview.
            Task { @MainActor [weak self] in
                guard let self, !self.palette.visible, !self.dial.visible, !self.modal else { return }
                self.perform {
                    guard self.desktop.visit == visit, self.displayGeneration == generation else {
                        throw Desktop.Problem.changed
                    }
                    try self.previewRecall(request, screen: screen, expected: revision)
                }
            }
        }
    }

    /// Bind the dial's exact choice to the same review as search, without parsing a workspace name.
    func reviewFromDial(on screen: NSScreen) -> (UUID) -> Void {
        let context = DialRecall(book: desktop.book, revision: desktop.revision, visit: desktop.visit,
                                 generation: displayGeneration)
        let key = screen.repriseKey
        let area = screen.visibleFrame
        return { [weak self] id in
            // Leave the dial event and close its panels before presenting a modal review.
            Task { @MainActor [weak self] in
                guard let self, !self.palette.visible, !self.dial.visible, !self.modal else { return }
                self.perform {
                    guard let desktop = self.desktop else { return }
                    let expected = desktop.revision
                    guard NSScreen.screens.contains(screen), screen.visibleFrame == area, screen.repriseKey == key,
                          let plan = context.resolve(id, in: desktop.book, revision: expected, visit: desktop.visit,
                                                     generation: self.displayGeneration, busy: self.opening)
                    else { throw Desktop.Problem.changed }
                    try desktop.confirmCatalogue()
                    try self.reviewRecall([plan], screen: screen, expected: expected)
                }
            }
        }
    }

    /// The workspace that this request from search switches to without a review, by the catalogue as it is now.
    /// The footer in search and the switch itself both ask here, so that Return does what the footer says.
    func directRecall(_ request: String) -> UUID? {
        RecallReview.direct(LocalRecall.candidates(request, in: desktop.book), projects: desktop.book.projects,
                            active: desktop.active.id)
    }

    private func previewRecall(_ request: String, screen: NSScreen, expected: Int64) throws {
        // Nothing to open or arrange leaves nothing to review. Search then switches as Return in the dial does.
        if let target = directRecall(request) {
            guard desktop.revision == expected, !opening else { throw Desktop.Problem.changed }
            try switchTo(target)
            return
        }
        try reviewRecall(LocalRecall.candidates(request, in: desktop.book), screen: screen, expected: expected)
    }

    private func reviewRecall(_ candidates: [LocalRecall], screen: NSScreen, expected: Int64) throws {
        guard desktop.revision == expected, !opening else { throw Desktop.Problem.changed }
        let visit = desktop.visit
        let generation = displayGeneration
        let choices = RecallChoice.choices(candidates, in: desktop.book)
        guard !choices.isEmpty else {
            if prompt("Vilken arbetsyta vill du ta fram?",
                      message: "Kontrollera namnet och layouten. Prova Studio 26/37/37 eller Studio 26/37/37 i två rader.",
                      button: "Sök igen", cancel: true) != nil { recall() }
            return
        }
        let key = screen.repriseKey
        let area = screen.visibleFrame
        let reviewed = try withDialogSequence {
            try decideRecall(choices, screen: screen, generation: generation, expected: expected)
                .map { ($0, placementApproval()) }
        }
        guard let (decision, initialApproval) = reviewed else { return }
        var approval = initialApproval
        func sameDisplay() -> Bool {
            displayGeneration == generation && NSScreen.screens.contains(screen)
                && screen.repriseKey == key && screen.visibleFrame == area
        }
        let checked = try RecallDocumentCheck.confirmed(decision.resources, validate: {
            guard desktop.revision == expected, desktop.visit == visit, !opening, sameDisplay() else {
                throw Desktop.Problem.changed
            }
            if decision.resources.document != nil && !ManagedWindow.trusted { throw Desktop.Problem.noPermission }
            try desktop.confirmCatalogue()
        }, approveOmission: { reason, remaining in
            guard let file = decision.resources.document else { return false }
            var details = [file.path]
            if remaining.hasWeb { details.append(ResourceRecall.describe(remaining, mode: decision.browser?.mode)) }
            if decision.layout != nil { details.append(decision.placement.summary + " · " + screen.localizedName) }
            let name = ConfigurationReview.quotedName(decision.target.project.name)
            return withDialogSequence {
                guard prompt("Ta fram \(name) utan dokumentet?", message: reason,
                             button: "Fortsätt utan dokumentet", cancel: true,
                             document: details.joined(separator: "\n\n")) != nil else { return false }
                approval = placementApproval()
                return true
            }
        })
        guard let checked else { return }
        try executeRecall(decision, resources: checked, screen: screen, approval: approval, sameDisplay: sameDisplay)
    }

    private struct RecallDecision {
        let target: DialItem
        let placement: RecallPlacement
        let layout: ZoneTemplate?
        let resources: ProjectResources
        let browser: ProjectBrowser.Preview?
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
        let available = ManagedWindow.trusted
        let offered = available ? resources : .empty
        let browser = offered.hasWeb ? desktop.browser.preview(project: target.id) : nil
        let summary = offered.hasContent ? ResourceRecall.describe(offered, mode: browser?.mode) : nil
        let options = RecallOptions(resources: offered, edgeTitle: ResourceRecall.edgeTitle(for: browser?.mode),
                                    edgeAvailable: browser?.mode != .uncertain)
        let canChoose = options.buttons.contains(where: { $0.isEnabled })
        let canArrange = available && (canChoose || !target.apps.isEmpty)
        let review = RecallReview(
            project: target.project.name, apps: target.apps, placement: placement,
            display: screen.localizedName, area: screen.visibleFrame.size,
            missing: !available && (plan.template != nil || resources.hasContent || !target.apps.isEmpty),
            options: options, canArrange: canArrange, summary: summary
        )
        guard let response = withDialog({ review.alert.runModal() }),
              let selected = try review.selection(response) else { return nil }
        return RecallDecision(target: target, placement: placement, layout: selected.layout,
                              resources: selected.resources, browser: selected.resources.hasWeb ? browser : nil,
                              missingWindows: available && placement.isExplicit && !canArrange)
    }

    private func executeRecall(_ decision: RecallDecision, resources: ProjectResources, screen: NSScreen,
                               approval: RecallPlacement.Approval,
                               sameDisplay: @escaping @MainActor () -> Bool) throws {
        let target = decision.target
        let placement = decision.placement
        let layout = decision.layout
        let skipped = "Placeringen hoppades över för att skydda dina ändringar."
        if (resources.hasContent || layout != nil) && !ManagedWindow.trusted { throw Desktop.Problem.noPermission }
        if let preview = decision.browser { try desktop.browser.validate(preview, project: target.id) }
        try switchTo(target.id, resume: false)
        guard resources.hasContent else {
            if let layout, !target.apps.isEmpty {
                guard sameDisplay() else { throw Desktop.Problem.changed }
                let result = try approval.arrange(in: placementContext(), delayed: false) { input in
                    try desktop.arrange(on: screen, template: layout, input: input)
                }
                // What the arrangement says about itself is not known here, so only the skipped one has a kind.
                if let result { inform(placement.summary + ". " + result) } else { inform(skipped, .warning) }
            } else if layout != nil || decision.missingWindows {
                inform("Inga kopplade fönster att ordna. Koppla fönster från Reprise-menyn.", .warning)
            }
            return
        }
        let visit = desktop.visit
        let revision = desktop.revision
        resourceOpening.start { [weak self] in
            guard let self else { return }
            let valid: @MainActor () -> Bool = {
                !Task.isCancelled && !self.modal && !self.dial.visible && !self.palette.visible && self.desktop.visit == visit &&
                self.desktop.active.id == target.id && self.desktop.revision == revision &&
                sameDisplay() && ManagedWindow.trusted
            }
            do {
                let status = try await ResourceRecall.run(resources: resources, preview: decision.browser,
                                                          desktop: desktop, stillCurrent: valid)
                guard valid() else { throw Desktop.Problem.changed }
                if let layout {
                    do {
                        try desktop.confirmCatalogue()
                        let result = try approval.arrange(in: placementContext(), delayed: true) { input in
                            try desktop.arrange(on: screen, template: layout, input: input)
                        }
                        if let result { inform(placement.summary + ". " + result + " " + status) }
                        else { inform(skipped + " " + status, .warning) }
                    } catch {
                        _ = prompt("Kontrollera fönstrens placering",
                                   message: placement.failure(after: status, error: error), button: "OK")
                    }
                } else { inform(status) }
            } catch {
                guard valid() else { inform("Öppningen avbröts. Kontrollera redan öppnade fönster.", .warning); return }
                let detail = (error as? LocalizedError)?.errorDescription ?? "Kontrollera aktuella fönster."
                _ = prompt(ResourceTexts.check, message: detail, button: "OK")
            }
        }
    }

    private func placementApproval() -> RecallPlacement.Approval {
        .init(input: .capture(), context: placementContext())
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
                    inform("Arbetsytan ändrades. Kontrollera Edge.", .warning)
                    return
                }
                try desktop.bindProjectWindow(window, to: id)
                inform("Edge · " + desktop.active.name, .done)
            } catch {
                if !valid() { inform("Öppningen avbröts. Kontrollera Edge i Dock.", .warning) }
                else { _ = prompt("Kontrollera Edge", message: error.localizedDescription, button: "OK") }
            }
        }
    }

    func newDocument() throws {
        guard !opening else { inform("Vänta tills öppningen är klar.", .failure); return }
        guard ManagedWindow.trusted else { throw Desktop.Problem.noPermission }
        let project = desktop.active
        let visit = desktop.visit
        let revision = desktop.revision
        let generation = displayGeneration
        let current: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }
            return !Task.isCancelled && !self.modal && !self.dial.visible && !self.palette.visible
                && !self.zonePicker.active && self.desktop.visit == visit && self.desktop.revision == revision
                && self.displayGeneration == generation && self.desktop.active.id == project.id && ManagedWindow.trusted
        }
        guard let choice = withDialog({ NewDocumentPanel.run(projectName: project.name) }) else { return }
        guard !opening, current() else { throw Desktop.Problem.changed }
        try desktop.confirmCatalogue()
        let file = choice.file
        if let plan = DocumentVisit(file: file, book: desktop.book, revision: revision,
                                    visit: visit, display: generation) {
            if approveVisit(plan, editing: false) { try visitOwner(plan) }
            return
        }
        guard !NewDocumentReference.alreadySaved(file, in: desktop.book) else {
            throw Desktop.Problem.savedDocument
        }
        var reference: NewDocumentReference?
        if choice.remember {
            guard let plan = NewDocumentReference(file: file, book: desktop.book, revision: revision,
                                                  visit: visit, generation: generation)
            else { throw Desktop.Problem.changed }
            if plan.replacesExisting, let original = project.options.resources.document {
                guard withDialog({
                    NewDocumentPanel.replacement(projectName: project.name, original: original, proposed: file)?
                        .runModal() == .alertSecondButtonReturn
                }) == true else { return }
            }
            reference = plan
        }
        guard !opening, current() else { throw Desktop.Problem.changed }
        try desktop.confirmCatalogue()
        let created = try WordDocument.createBlank(at: file)
        resourceOpening.start { [weak self, reference] in
            guard let self else { return }
            let result = await NewDocumentFlow.finish(reference: reference, validate: {
                guard current() else { throw Desktop.Problem.changed }
                try created.validate()
            }, open: {
                try self.desktop.confirmCatalogue()
                return try await WordDocument.open(created, stillCurrent: current)
            }, verify: { window in
                try self.desktop.confirmCatalogue()
                guard window.represents(document: file) else { throw Desktop.Problem.changed }
            }, bind: { window, verify in
                try self.desktop.bindProjectWindow(window, to: project.id, verify: verify)
            }, save: { plan in
                guard let resources = plan.resources(in: self.desktop.book, revision: self.desktop.revision,
                                                     visit: self.desktop.visit, generation: self.displayGeneration)
                else { throw Desktop.Problem.changed }
                try self.desktop.configure(plan.project) { $0.resources = resources }
            })
            switch result {
            case .unconfirmed:
                inform("Dokumentet har skapats. Kopplingen till Word kunde inte bekräftas.", .warning)
            case .bound:
                inform("Word-fönstret hör nu till " + project.name, .done)
            case .referenceUnconfirmed:
                inform(ResourceTexts.unconfirmedPath, .warning)
            case .remembered:
                inform("Word-fönstret är kopplat och sökvägen sparad i " + project.name, .done)
            }
        }
    }

    func editResources() throws {
        guard !opening, !modal else { return }
        let revision = desktop.revision
        let visit = desktop.visit
        let decision = try withDialogSequence {
            try reviewResources(edit: { draft in
                withDialog { ResourcesEditor.run(initial: draft) }
            }, approve: { approveVisit($0, editing: true) })
        }
        // Restore the previous focus before bringing the other workspace forward.
        switch decision {
        case .visit(let plan): try visitOwner(plan)
        case .save(let project, let resources):
            guard desktop.revision == revision, desktop.visit == visit else { throw Desktop.Problem.changed }
            try desktop.configure(project) { $0.resources = resources }
            inform("Sparat lokalt · Öppna via Sök arbetsyta i Reprise-menyn", .done)
        case nil: break
        }
    }

    enum ResourceDecision {
        case save(UUID, ProjectResources)
        case visit(DocumentVisit)
    }

    /// Keep a rejected draft local, including its tabs and chat. Each decision
    /// applies only to the project and revision that opened the editor.
    func reviewResources(edit: (ProjectResources) -> ProjectResources?,
                         approve: (DocumentVisit) -> Bool) throws -> ResourceDecision? {
        let project = desktop.active
        let revision = desktop.revision
        let visit = desktop.visit
        let display = displayGeneration
        func check() throws {
            guard !opening, !modal, desktop.active.id == project.id,
                  desktop.revision == revision, desktop.visit == visit,
                  displayGeneration == display else { throw Desktop.Problem.changed }
            try desktop.confirmCatalogue()
        }
        var draft = project.options.resources
        while let result = edit(draft) {
            try check()
            guard let file = result.document,
                  let plan = DocumentVisit(file: file, book: desktop.book, revision: revision,
                                           visit: visit, display: display)
            else { return .save(project.id, result) }
            if approve(plan) { return .visit(plan) }
            try check()
            draft = result
        }
        return nil
    }

    private func approveVisit(_ plan: DocumentVisit, editing: Bool) -> Bool {
        withDialog {
            DocumentVisitPrompt.alert(name: plan.name, editing: editing).runModal() == .alertSecondButtonReturn
        } == true
    }

    func visitOwner(_ plan: DocumentVisit) throws {
        guard !opening, !modal, !palette.visible, !dial.visible,
              plan.matches(book: desktop.book, revision: desktop.revision, visit: desktop.visit,
                           display: displayGeneration) else { throw Desktop.Problem.changed }
        try desktop.confirmCatalogue()
        try switchTo(plan.destination, resume: false)
    }
}
