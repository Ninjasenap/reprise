import AppKit
import RepriseCore
import RepriseMac

enum ResolveLinkFailure: String, LocalizedError {
    case focus = "Fönstret du valde är inte längre i fokus. Inget kopplades. Välj fönstret och försök igen."
    var errorDescription: String? { rawValue }
}

/// The user points out which window a saved rule means. The rule itself is never changed.
@MainActor
enum ResolveLink {
    /// The dialog hands focus back asynchronously. Wait briefly, but never activate anything here.
    static let attempts = 20
    static let interval = Duration.milliseconds(100)

    /// Only a rule that the active workspace owns or shares, for exactly this app. Competing owners give no rule.
    static func rule(for bundleID: String, in rules: [DurableLink], active: UUID, known: Set<UUID>) -> DurableLink? {
        RestoreRules.eligible(rules, active: active, known: known).first { $0.app.bundleID == bundleID }
    }

    /// Verifies process and focus on both sides of the consent. Returns false if the user cancels.
    /// `commit` must repeat every check itself, without suspending.
    static func run(
        current: @MainActor () -> Bool, focused: @MainActor () -> Bool,
        verify: @MainActor () async throws -> Void, consent: @MainActor () -> Bool,
        pause: @MainActor () async throws -> Void, commit: @MainActor () throws -> Void
    ) async throws -> Bool {
        // The focus read can block on another process, so the state is checked again afterwards.
        func requireExact() throws {
            guard current() else { throw Desktop.Problem.changed }
            guard focused() else { throw ResolveLinkFailure.focus }
            guard current() else { throw Desktop.Problem.changed }
        }
        try requireExact()
        try await verify()
        try requireExact()
        guard consent() else { return false }
        for _ in 0..<attempts {
            guard current() else { throw Desktop.Problem.changed }
            if focused() { break }
            try await pause()
        }
        try requireExact()
        try await verify()
        try requireExact()
        try commit()
        return true
    }
}

extension AppDelegate {
    /// Nil if the window, or any other window of the same process, is already linked or pinned.
    func resolvableLink(_ window: ManagedWindow, in rules: [DurableLink]) -> (rule: DurableLink, app: NSRunningApplication)? {
        guard let desktop, desktop.sharing(for: window) == nil,
              let app = NSWorkspace.shared.runningApplications.first(where: { window.belongs(to: $0) }),
              let id = app.bundleIdentifier,
              let rule = ResolveLink.rule(for: id, in: rules, active: desktop.active.id,
                                          known: Set(desktop.book.projects.map(\.id))),
              restoreProcess(id)?.isEqual(app) == true, desktop.linkedWindow(in: app) == nil
        else { return nil }
        return (rule, app)
    }

    /// Links exactly the window that was focused when the menu opened.
    func resolveLink(_ rule: DurableLink, to window: ManagedWindow, service: RestoreService) throws {
        guard let context = restoreContext(), let found = resolvableLink(window, in: try service.store.load()),
              found.rule == rule else { throw Desktop.Problem.changed }
        let process = found.app
        let projects = desktop.book.projects
        // The rule's owner, which need not be the active workspace.
        guard let project = projects.first(where: { $0.id == rule.app.workspace })
        else { throw Desktop.Problem.changed }
        let plan = RestoreRules.plan(rule, known: Set(projects.map(\.id)))
        let names = projects.filter { plan.shares.contains($0.id) }.map(\.name)
        let current: @MainActor () -> Bool = { [weak self] in
            self?.restoreContext() == context && !process.isTerminated
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let linked = try await ResolveLink.run(
                    current: current, focused: { window.stillFocused() },
                    verify: { try await Self.verifyRestore(rule.app, process: process) },
                    consent: {
                        self.prompt("Koppla det valda fönstret till \(project.name)?",
                                    message: Self.resolveMessage(app: window.appName, shares: names, zones: plan.zones.count),
                                    button: "Koppla", cancel: true) != nil
                    },
                    pause: { try await Task.sleep(for: ResolveLink.interval) },
                    commit: {
                        try self.desktop.restoreLink(window, plan: plan, owner: project.id) {
                            guard NSEvent.pressedMouseButtons & 1 == 0,
                                  // The rule may have been forgotten or replaced meanwhile.
                                  let last = self.resolvableLink(window, in: try service.store.load()),
                                  last.rule == rule, last.app.isEqual(process)
                            else { throw Desktop.Problem.changed }
                            try self.desktop.confirmCatalogue()
                            guard window.stillFocused() else { throw ResolveLinkFailure.focus }
                            guard current() else { throw Desktop.Problem.changed }
                        }
                    }
                )
                guard linked else { return }
                self.desktop.allowRestoring(rule.app.bundleID, in: project.id)
                service.settle(rule, process)
                self.inform("Fönstret i \(window.appName) är kopplat till \(project.name) enligt den sparade regeln.")
            } catch {
                self.perform { throw error }
            }
        }
    }

    static func resolveMessage(app: String, shares: [String], zones: Int) -> String {
        let scope = shares.isEmpty ? "Det delas inte med andra arbetsytor."
            : "Det delas med \(shares.joined(separator: ", ")). Antal valda zoner: \(zones)."
        return "Fönstret i \(app) som var i fokus när du öppnade menyn kopplas enligt den sparade regeln. \(scope)\n\n"
            + "Fönstret flyttas inte nu. Regeln gäller appen, inte fönstret. Har appen flera fönster när Reprise har "
            + "startats om behöver du välja fönster igen."
    }
}
