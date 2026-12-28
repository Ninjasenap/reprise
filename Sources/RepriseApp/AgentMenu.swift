import AppKit
import RepriseCore
import RepriseMac

@MainActor private let agentSession = AgentSession<ManagedWindow>()
@MainActor private var agentScope = AgentScope()

extension AppDelegate {
    private struct AgentApproval {
        let review: AgentSession<ManagedWindow>.Review
        let display: ConfigurationDisplay
        let zones: [CGRect]
        let frames: [CGRect]
        let revision: Int64
        let visit: UUID
        let manual: UInt64
        let scope: AgentScope.Ticket
    }

    /// Reads only the front window that the user selected before opening the menu.
    func addAgentMenu(to menu: NSMenu) {
        guard let desktop else { return }
        let front = opening ? nil : try? desktop.front()
        let screen = desktop.zoneSelection(for: front, generation: displayGeneration)?.display
            ?? NSScreen.main ?? NSScreen.screens.first
        let display = ConfigurationDisplay.capture(screen, generation: displayGeneration)
        let count = agentSession.captures.count

        let agent = submenu("Planera fönster med AI", in: menu)
        let capture = add("Välj främsta fönstret" + (front.map { " i " + $0.appName } ?? "") + "…", to: agent) { owner in
            guard let front else { throw Desktop.Problem.noWindow }
            try owner.captureAgentWindow(front)
        }
        capture.isEnabled = front != nil && count < AgentHandoff.maximumWindows
        capture.toolTip = "Du väljer ett fönster i taget och skriver själv etiketten. Fönstertitlar läses inte."
        syncAgentScope()
        let scope = agentScope.ticket
        addAgentScopeMenu(to: agent, ticket: scope)
        let shared = agentScope.selected.count
        let copy = add("Kopiera underlag (arbetsytor \(shared), valda fönster \(count))…", to: agent) { owner in
            guard let display else { throw Desktop.Problem.displayChanged }
            try owner.copyAgentHandoff(display, scope: scope)
        }
        copy.isEnabled = !opening && display != nil
        copy.toolTip = count == 0
            ? "Utan valda fönster kan planen bara byta till en annan arbetsyta som delas."
            : agentSession.captures.map(\.label).joined(separator: ", ")
        add("Klistra in plan…", to: agent) { try $0.reviewAgentPlan() }
            .isEnabled = !opening && ManagedWindow.trusted && agentSession.hasHandoff && agentScope.hasCurrentHandoff
        agent.addItem(.separator())
        add("Rensa valda fönster", to: agent) { owner in
            agentSession.clear()
            owner.inform("Valen har rensats. Inga fönster har ändrats.")
        }.isEnabled = count > 0
    }

    private func syncAgentScope() {
        agentScope.sync(projects: desktop.book.projects.map(\.id), active: desktop.active.id, visit: desktop.visit)
    }

    private func addAgentScopeMenu(to menu: NSMenu, ticket: AgentScope.Ticket) {
        let projects = desktop.book.projects
        let selected = agentScope.selected
        let names = projects.filter { selected.contains($0.id) }.map(\.name)
        let choices = submenu("Arbetsytor som delas (\(names.count) av \(projects.count))", in: menu)
        add(AgentScope.summary(names, total: projects.count), to: choices) { _ in }.isEnabled = false
        choices.addItem(.separator())
        for project in projects {
            let row = add(project.name + (project.id == desktop.active.id ? " (aktiv)" : ""), to: choices) {
                try $0.toggleAgentProject(project.id, ticket: ticket)
            }
            row.state = selected.contains(project.id) ? .on : .off
            row.isEnabled = !opening && selected != [project.id]
            row.toolTip = selected == [project.id]
                ? "Minst en arbetsyta måste ingå. Lägg till en annan innan du tar bort den här."
                : "Ett ändrat urval gör ett tidigare kopierat underlag ogiltigt."
        }
    }

    private func toggleAgentProject(_ id: UUID, ticket: AgentScope.Ticket) throws {
        guard !opening else { throw Desktop.Problem.changed }
        syncAgentScope()
        try agentScope.toggle(id, expected: ticket, dialog: modal || reviewingDialogs)
        let projects = desktop.book.projects
        let names = projects.filter { agentScope.selected.contains($0.id) }.map(\.name)
        inform(AgentScope.summary(names, total: projects.count))
    }

    private func captureAgentWindow(_ window: ManagedWindow) throws {
        guard !opening, window.stillFocused() else { throw Desktop.Problem.noWindow }
        try desktop.requireAgentEligible(window)
        let revision = desktop.revision
        let visit = desktop.visit
        guard let label = prompt(
            "Välj fönstret i \(window.appName) för överlämningen?",
            message: "Skriv en etikett som får delas med din AI, till exempel Rapport. Fönstret kopplas eller flyttas inte nu.",
            initial: "", button: "Välj", cancel: true) else { return }
        guard !opening, desktop.revision == revision, desktop.visit == visit, window.alive else {
            throw Desktop.Problem.changed
        }
        try desktop.requireAgentEligible(window)
        try agentSession.capture(window, label: label) { $0.same(as: $1) }
        inform("Valt för överlämning · \(agentSession.captures.count)")
    }

    private func copyAgentHandoff(_ display: ConfigurationDisplay, scope: AgentScope.Ticket) throws {
        guard !opening else { throw Desktop.Problem.changed }
        syncAgentScope()
        try agentScope.require(scope)
        try display.verify(generation: displayGeneration)
        agentSession.prune { $0.closed }
        for item in agentSession.captures { try desktop.requireAgentEligible(item.handle) }
        let revision = desktop.revision
        let visit = desktop.visit
        let selected = agentScope.selected
        let projects = desktop.book.projects.filter { selected.contains($0.id) }
        let handoff = try agentSession.prepare(workspaces: projects.map {
            .init(id: $0.id, name: $0.name, template: $0.template(for: display.id.uuidString))
        }, now: Date())
        let text = try handoff.prompt()
        guard prompt(
            "Kopiera underlag för fönsterplanering?",
            message: AgentScope.disclosure(names: projects.map(\.name), total: desktop.book.projects.count,
                                           labels: agentSession.captures.map(\.label), display: display.name),
            button: "Kopiera", cancel: true, document: text) != nil else { return }
        guard !opening, desktop.revision == revision, desktop.visit == visit else { throw Desktop.Problem.changed }
        try display.verify(generation: displayGeneration)
        try desktop.confirmCatalogue()
        try agentScope.require(scope)
        try copyApprovedText(text)
        try agentScope.markIssued(scope)
        agentSession.activate(handoff, revision: revision, visit: visit, display: display)
        inform("Kopierat · Klistra in svaret i Reprise inom 15 minuter")
    }

    private func reviewAgentPlan() throws {
        // End the dialog sequence before any effect, so its focus restoration precedes the switch.
        guard let approval = try withDialogSequence({ try approveAgentPlan() }) else { return }
        try applyAgentPlan(approval)
    }

    private func approveAgentPlan() throws -> AgentApproval? {
        guard agentScope.hasCurrentHandoff else { throw AgentProblem.stale }
        let scope = agentScope.ticket
        let revision = desktop.revision
        let visit = desktop.visit
        var draft = ""
        var hint = "Klistra in enbart JSON-svaret. Nästa steg visar vad som skulle hända."
        let review: AgentSession<ManagedWindow>.Review
        paste: while true {
            guard let input = prompt("Granska plan från AI", message: hint, button: "Förhandsvisa",
                                     cancel: true, document: draft, editable: true) else { return nil }
            guard !opening, desktop.revision == revision, desktop.visit == visit,
                  agentScope.ticket == scope else { throw AgentProblem.stale }
            do {
                review = try agentSession.review(Data(input.utf8), revision: revision, visit: visit, now: Date())
                break paste
            } catch AgentHandoff.Failure.invalid {
                draft = input
                hint = "Inget har ändrats. Kontrollera att svaret bara innehåller JSON i rätt format, med kända id, giltiga zoner och högst ett fönster per zon. En föreslagen layout behöver giltiga bredder och höjder samt minst ett fönster. Ta bort eventuella kodblock."
            }
        }

        // Changing Space advances the generation. Accept that between copy and paste,
        // but require the same screen and usable area, then pin the current generation.
        let issued = review.display
        let display = ConfigurationDisplay(id: issued.id, name: issued.name, frame: issued.frame,
                                           area: issued.area, generation: displayGeneration)
        try display.verify(generation: displayGeneration)
        guard let project = desktop.book.projects.first(where: { $0.id == review.workspace.id }) else {
            throw AgentProblem.stale
        }
        try review.requireCurrent(project.template(for: display.id.uuidString))
        let template = review.template
        let temporary = review.layout != nil
        let zones = template.frames(in: display.area)
        guard zones.count == template.zoneCount else { throw Desktop.Problem.displayChanged }

        let manual = desktop.manualGeneration
        let frames = try desktop.agentFrames(review.targets.map(\.capture.handle))
        let switching = project.id != desktop.active.id
        let placing = !review.targets.isEmpty
        guard switching || placing else {
            // Nothing to approve, so the handoff stays available for another reply.
            inform("Arbetsytan är redan aktiv. Planen ändrar inget.")
            return nil
        }
        var lines = [(switching ? "Byt till  " : "Stanna på  ") + ConfigurationReview.quotedName(project.name)]
        if placing {
            lines += ["Skärm  " + ConfigurationReview.quotedName(display.name),
                      AgentPreview.layoutLine(template, temporary: temporary), ""]
            lines += review.targets.map {
                "Zon \($0.zone + 1)  \(ConfigurationReview.quotedName($0.capture.label)) · \($0.capture.handle.appName)"
            }
        }
        if !review.omitted.isEmpty {
            lines += ["", "Ingår inte i planen  " + review.omitted.map(ConfigurationReview.quotedName).joined(separator: ", ")]
        }
        guard prompt(
            "Genomför planen?",
            message: AgentPreview.message(switching: switching, placing: placing, temporary: temporary),
            button: "Genomför", cancel: true, document: lines.joined(separator: "\n"),
            diagram: placing ? LayoutDiagram(template: template, width: display.area.width,
                                             height: display.area.height, compact: true) : nil) != nil
        else { return nil }
        return AgentApproval(review: review, display: display, zones: zones, frames: frames,
                             revision: revision, visit: visit, manual: manual, scope: scope)
    }

    private func applyAgentPlan(_ approval: AgentApproval) throws {
        let input = PlacementInput.capture()
        let review = approval.review
        let handles = review.targets.map(\.capture.handle)
        guard !opening, desktop.revision == approval.revision, desktop.visit == approval.visit,
              desktop.manualGeneration == approval.manual,
              agentScope.ticket == approval.scope else { throw AgentProblem.stale }
        try approval.display.verify(generation: displayGeneration)
        try desktop.confirmCatalogue()
        try requireCurrentLayout(approval)
        guard try desktop.agentFrames(handles) == approval.frames, input.unchanged else {
            throw Desktop.Problem.changed
        }

        try agentSession.consume(review, now: Date())
        if desktop.active.id != review.workspace.id {
            try switchTo(review.workspace.id, resume: false)
        } else {
            // No switch happens, but the visit must still keep exactly what was approved.
            blockRestore()
        }
        // A switch-only plan ends like an ordinary switch, which reports its own focus problems.
        guard !review.targets.isEmpty else { return }
        let moves = zip(review.targets, approval.frames).map { target, frame in
            Desktop.AgentMove(window: target.capture.handle, before: frame, after: approval.zones[target.zone])
        }
        do {
            try desktop.placeAndBindAgentWindows(moves, project: review.workspace.id, input: input) {
                try approval.display.verify(generation: self.displayGeneration)
                try self.requireCurrentLayout(approval)
            }
        } catch { throw AgentProblem.incomplete }
        inform("Planen är klar · Kopplade fönster \(moves.count)")
    }

    private func requireCurrentLayout(_ approval: AgentApproval) throws {
        let project = desktop.book.projects.first { $0.id == approval.review.workspace.id }
        try approval.review.requireCurrent(project?.template(for: approval.display.id.uuidString))
    }
}
