import AppKit
import RepriseCore
import RepriseMac

@MainActor private let agentSession = AgentSession<ManagedWindow>()
@MainActor private var agentScope = AgentScope()
@MainActor private let agentBridge = AgentBridge()
@MainActor private var agentBridgeTimer: Timer?
@MainActor private var agentBridgeQuit: (any NSObjectProtocol)?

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

    private struct AgentDraft {
        let handoff: AgentHandoff
        let text: String
        let names: [String]
        let revision: Int64
        let visit: UUID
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
        syncAgentBridge()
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
            .isEnabled = !opening && ManagedWindow.trusted && agentSession.hasHandoff
                && agentScope.hasCurrentHandoff && !agentBridge.active
        agent.addItem(.separator())
        let share = add("Dela med lokal MCP-klient…", to: agent) { owner in
            guard let display else { throw Desktop.Problem.displayChanged }
            try owner.shareAgentHandoff(display, scope: scope)
        }
        share.isEnabled = !opening && display != nil
        share.toolTip = "Kräver en kod från verktyget reprise_pair. Du granskar texten innan den delas."
        add("Hämta förslag", to: agent) { try $0.reviewAgentProposal() }
            .isEnabled = !opening && ManagedWindow.trusted && agentBridge.active
        add("Återkalla MCP-delning", to: agent) { owner in
            let confirmed = owner.closeAgentBridge()
            owner.inform(confirmed
                ? "Delningen är återkallad. Text som redan har lästs kan inte återkallas."
                : "Delningen är avslutad i Reprise, men MCP-klienten bekräftade inte. Avsluta klienten om den fortfarande körs.",
                confirmed ? .done : .warning)
        }.isEnabled = agentBridge.active
        agent.addItem(.separator())
        add("Rensa valda fönster", to: agent) { owner in
            owner.closeAgentBridge()
            agentSession.clear()
            owner.inform("Valen har rensats. Inga fönster har ändrats.", .done)
        }.isEnabled = count > 0
    }

    private func syncAgentScope() {
        agentScope.sync(projects: desktop.book.projects.map(\.id), active: desktop.active.id, visit: desktop.visit)
    }

    /// Closes the MCP exchange as soon as its handoff no longer matches the current state.
    private func syncAgentBridge() {
        guard agentBridge.active, desktop != nil else { return }
        syncAgentScope()
        let current = agentSession.token.map {
            AgentBridge.Binding(token: $0, revision: desktop.revision, visit: desktop.visit)
        }
        guard agentScope.hasCurrentHandoff, agentBridge.matches(current, now: Date()) else {
            closeAgentBridge()
            return
        }
    }

    /// Leaves a clipboard handoff alone, since only one of the two can be outstanding.
    @discardableResult
    private func closeAgentBridge() -> Bool {
        agentBridgeTimer?.invalidate()
        agentBridgeTimer = nil
        if let agentBridgeQuit { NotificationCenter.default.removeObserver(agentBridgeQuit) }
        agentBridgeQuit = nil
        guard agentBridge.active else { return true }
        agentSession.withdraw()
        return agentBridge.close()
    }

    /// Runs only while a handoff is shared, and covers expiry and switches made outside this menu.
    private func watchAgentBridge() {
        agentBridgeTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.syncAgentBridge() }
        }
        agentBridgeQuit = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.closeAgentBridge() }
        }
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
        syncAgentBridge()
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
        syncAgentBridge()
        inform("Valt för överlämning · \(agentSession.captures.count)", .done)
    }

    private func draftAgentHandoff(_ display: ConfigurationDisplay, scope: AgentScope.Ticket,
                                   delivery: AgentHandoff.Delivery) throws -> AgentDraft {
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
        return AgentDraft(handoff: handoff, text: try handoff.prompt(for: delivery), names: projects.map(\.name),
                          revision: revision, visit: visit)
    }

    /// Repeats the state checks after the preview, immediately before anything is shared.
    private func requireCurrent(_ draft: AgentDraft, display: ConfigurationDisplay, scope: AgentScope.Ticket) throws {
        guard !opening, desktop.revision == draft.revision, desktop.visit == draft.visit else {
            throw Desktop.Problem.changed
        }
        try display.verify(generation: displayGeneration)
        try desktop.confirmCatalogue()
        try agentScope.require(scope)
    }

    private func copyAgentHandoff(_ display: ConfigurationDisplay, scope: AgentScope.Ticket) throws {
        let draft = try draftAgentHandoff(display, scope: scope, delivery: .clipboard)
        guard prompt(
            "Kopiera underlag för fönsterplanering?",
            message: AgentScope.disclosure(names: draft.names, total: desktop.book.projects.count,
                                           labels: agentSession.captures.map(\.label), display: display.name),
            button: "Kopiera", cancel: true, document: draft.text) != nil else { return }
        try requireCurrent(draft, display: display, scope: scope)
        try copyApprovedText(draft.text)
        closeAgentBridge()
        try agentScope.markIssued(scope)
        agentSession.activate(draft.handoff, revision: draft.revision, visit: draft.visit, display: display)
        inform("Kopierat · Klistra in svaret i Reprise inom 15 minuter", .done)
    }

    private func shareAgentHandoff(_ display: ConfigurationDisplay, scope: AgentScope.Ticket) throws {
        try withDialogSequence {
            guard let raw = prompt(
                "Anslut till en lokal MCP-klient?",
                message: "Be din AI att använda verktyget reprise_pair och skriv koden som visas. Använd bara en kod från en klient som du själv har startat och litar på. Inget delas förrän du har granskat texten i nästa steg.",
                initial: "", button: "Fortsätt", cancel: true) else { return }
            guard let code = AgentBridge.code(raw) else { throw AgentBridge.Problem.code }
            let draft = try draftAgentHandoff(display, scope: scope, delivery: .mcp)
            let labels = agentSession.captures.map(\.label)
            guard prompt(
                "Dela underlaget med MCP-klienten?",
                message: AgentScope.disclosure(names: draft.names, total: desktop.book.projects.count,
                                               labels: labels, display: display.name, notice: AgentBridge.notice),
                button: "Dela", cancel: true, document: draft.text) != nil else { return }
            try requireCurrent(draft, display: display, scope: scope)
            for item in agentSession.captures { try desktop.requireAgentEligible(item.handle) }
            guard draft.handoff.valid(at: Date()) else { throw AgentProblem.expired }

            closeAgentBridge()
            try agentBridge.open(
                draft.text, code: code,
                binding: .init(token: draft.handoff.token, revision: draft.revision, visit: draft.visit),
                issued: draft.handoff.issued, expires: draft.handoff.expires)
            agentSession.activate(draft.handoff, revision: draft.revision, visit: draft.visit, display: display)
            watchAgentBridge()
            do { try agentScope.markIssued(scope) }
            catch {
                closeAgentBridge()
                throw error
            }
            inform("Delat · Välj Hämta förslag när din AI är klar", .done)
        }
    }

    private func reviewAgentProposal() throws {
        guard let approval = try withDialogSequence({ try approveAgentProposal() }) else { return }
        try applyAgentPlan(approval)
    }

    private func approveAgentProposal() throws -> AgentApproval? {
        guard !opening else { throw Desktop.Problem.changed }
        syncAgentBridge()
        guard agentBridge.active else { throw AgentBridge.Problem.stale }
        let text: String
        do { text = try agentBridge.proposal() }
        catch {
            // A permanent failure has ended the exchange, so its handoff and timer must end too.
            if !agentBridge.active {
                agentSession.withdraw()
                closeAgentBridge()
            }
            throw error
        }
        let revision = desktop.revision
        let visit = desktop.visit
        let review: AgentSession<ManagedWindow>.Review
        do { review = try agentSession.review(Data(text.utf8), revision: revision, visit: visit, now: Date()) }
        catch {
            // The client can submit only one plan, so a rejected one ends the exchange.
            closeAgentBridge()
            if case AgentHandoff.Failure.invalid = error { throw AgentBridge.Problem.invalid }
            throw AgentBridge.Problem.stale
        }
        do { return try approveAgentReview(review, revision: revision, visit: visit, scope: agentScope.ticket) }
        catch AgentProblem.stale {
            // The shared text refers to an older layout, so reopening the same plan cannot succeed.
            closeAgentBridge()
            throw AgentBridge.Problem.stale
        }
    }

    private func reviewAgentPlan() throws {
        // End the dialog sequence before any effect, so its focus restoration precedes the switch.
        guard let approval = try withDialogSequence({ try approveAgentPlan() }) else { return }
        try applyAgentPlan(approval)
    }

    private func approveAgentPlan() throws -> AgentApproval? {
        guard agentScope.hasCurrentHandoff, !agentBridge.active else { throw AgentProblem.stale }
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
        return try approveAgentReview(review, revision: revision, visit: visit, scope: scope)
    }

    /// The same local approval for pasted and MCP plans.
    private func approveAgentReview(_ review: AgentSession<ManagedWindow>.Review, revision: Int64,
                                    visit: UUID, scope: AgentScope.Ticket) throws -> AgentApproval? {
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
        // Local use has ended. Tell the peer last, so a slow answer cannot delay the placement.
        defer { closeAgentBridge() }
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
        inform("Planen är klar · Kopplade fönster \(moves.count)", .done)
    }

    private func requireCurrentLayout(_ approval: AgentApproval) throws {
        let project = desktop.book.projects.first { $0.id == approval.review.workspace.id }
        try approval.review.requireCurrent(project?.template(for: approval.display.id.uuidString))
    }
}
