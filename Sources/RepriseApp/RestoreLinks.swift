import AppKit
import RepriseCore
import RepriseMac

enum RestoreFailure: LocalizedError, Equatable {
    case conflict(String)
    case invalid

    var errorDescription: String? {
        switch self {
        case .conflict(let name): "Appen har redan en sparad koppling för \(name). Glöm den först."
        case .invalid: "Kopplingen kunde inte sparas. Kontrollera appen, delningen och zonerna."
        }
    }
}

/// Pure decisions about saved rules. Nothing here reads a window or a process.
enum RestoreRules {
    struct Plan: Equatable, Sendable {
        let shares: Set<UUID>
        let zones: [UUID: SharedZone]
    }

    struct Key: Hashable, Sendable {
        let workspace: UUID
        let bundleID: String

        init(_ app: LinkApp) {
            workspace = app.workspace
            // LaunchServices compares identifiers without regard to case.
            bundleID = app.bundleID.lowercased()
        }
    }

    /// Rules owned by the active workspace or shared with it. The owner never changes. An app claimed by two existing workspaces is ambiguous.
    static func eligible(_ rules: [DurableLink], active: UUID, known: Set<UUID>) -> [DurableLink] {
        guard known.contains(active) else { return [] }
        let live = rules.filter { known.contains($0.app.workspace) }
        let claims = Dictionary(grouping: live) { $0.app.bundleID.lowercased() }
        return live.filter {
            ($0.app.workspace == active || $0.shares.contains(active))
                && claims[$0.app.bundleID.lowercased()]?.count == 1
        }
    }

    /// Removed workspaces are ignored. Without a remaining share there are no zones either.
    static func plan(_ rule: DurableLink, known: Set<UUID>) -> Plan {
        let owner = rule.app.workspace
        let shares = rule.shares.intersection(known).subtracting([owner])
        guard !shares.isEmpty else { return Plan(shares: [], zones: [:]) }
        let members = shares.union([owner])
        return Plan(shares: shares, zones: rule.zones.filter { members.contains($0.key) })
    }

    /// The other existing workspace that already has a rule for the same app.
    static func conflict(_ app: LinkApp, in rules: [DurableLink], known: Set<UUID>) -> UUID? {
        rules.first {
            $0.app.workspace != app.workspace && known.contains($0.app.workspace)
                && $0.app.bundleID.lowercased() == app.bundleID.lowercased()
        }?.app.workspace
    }

    /// Replaces the same workspace's rule, or one left by a removed workspace. The store holds one rule per
    /// app, so another existing owner's rule is refused. Callers name that owner through `conflict` first.
    static func adding(_ rule: DurableLink, to rules: [DurableLink], known: Set<UUID>) throws -> [DurableLink] {
        guard conflict(rule.app, in: rules, known: known) == nil
        else { throw RestoreFailure.conflict("en annan arbetsyta") }
        return rules.filter { $0.key != rule.key } + [rule]
    }

    /// What a window gets when it is linked in `active` and the app already has a rule: the saved sharing,
    /// plus the active workspace unless it owns the rule.
    static func joining(_ rule: DurableLink, active: UUID, known: Set<UUID>) -> Plan {
        let saved = plan(rule, known: known)
        guard rule.app.workspace != active else { return saved }
        return Plan(shares: saved.shares.union([active]), zones: saved.zones)
    }

    static func removing(_ rule: DurableLink, from rules: [DurableLink]) -> [DurableLink] {
        rules.filter { Key($0.app) != Key(rule.app) }
    }
}

/// Limits how long one app can delay the rules after it. Only an app that is still starting gets the
/// long wait. Giving up links and settles nothing, so a later pass tries the rule again.
@MainActor
final class RestorePace {
    /// Inconclusive looks allowed for an app that has been running for a while.
    static let patience = 3
    private var waits = 0
    /// The app itself showed several windows. An exhausted wait does not count.
    private(set) var several = false

    /// Measured from the launch, so apps that start together share one wait.
    static func launching(_ launched: Date?, now: Date = Date()) -> Bool {
        guard let launched else { return false }
        let age = now.timeIntervalSince(launched)
        return age >= 0 && .seconds(age) < ResumeBinding.limit
    }

    /// Apps that are still starting go last. The order is otherwise unchanged.
    static func ordered<Rule>(_ rules: [Rule], launching: (Rule) -> Bool) -> [Rule] {
        let marked = rules.map { (rule: $0, late: launching($0)) }
        return marked.filter { !$0.late }.map(\.rule) + marked.filter(\.late).map(\.rule)
    }

    /// Ends the wait by reporting an ambiguous look, which is never linked.
    func check<Handle>(_ sight: SoleWindow<Handle>, launching: Bool,
                       concealed: () -> Bool) -> SoleWindow<Handle> {
        if case .ambiguous = sight { several = true }
        guard case .waiting = sight else { return sight }
        waits += 1
        if concealed() || (!launching && waits >= Self.patience) { return .ambiguous }
        return .waiting
    }

    /// True only if the app is hidden or every window is confirmed minimized. Reads no titles and
    /// changes nothing. A failed read or an app without windows is not proof.
    static func concealed(_ app: NSRunningApplication) -> Bool {
        if app.isHidden { return true }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.3)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AnyObject], !windows.isEmpty else { return false }
        return windows.allSatisfy { window in
            guard CFGetTypeID(window) == AXUIElementGetTypeID() else { return false }
            let element = window as! AXUIElement
            AXUIElementSetMessagingTimeout(element, 0.3)
            var minimized: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute as CFString, &minimized) == .success
                && (minimized as? Bool) == true
        }
    }
}

/// Holds the current pass and what this run has already settled. Rules themselves stay on disk.
@MainActor
final class RestoreService {
    static let shared = RestoreService(store: DurableStore(
        directory: URL.applicationSupportDirectory.appendingPathComponent("Reprise", isDirectory: true)))

    let store: DurableStore
    private var task: Task<Void, Never>?
    // One settled process per rule. A relaunched app is a new process and gets a new attempt.
    private var settled: [RestoreRules.Key: (app: NSRunningApplication, launched: Date?)] = [:]

    init(store: DurableStore) { self.store = store }

    func cancel() {
        task?.cancel()
        task = nil
    }

    func start(_ work: @escaping @MainActor () async -> Void) {
        cancel()
        task = Task { @MainActor in await work() }
    }

    func waitForCurrent() async { await task?.value }

    func isSettled(_ rule: DurableLink, _ process: NSRunningApplication) -> Bool {
        guard let entry = settled[.init(rule.app)] else { return false }
        return entry.app.isEqual(process) && entry.launched == process.launchDate
    }

    func settle(_ rule: DurableLink, _ process: NSRunningApplication) {
        settled[.init(rule.app)] = (process, process.launchDate)
    }

    // Ambiguity never settles a rule, so the hint needs its own memory to avoid repeating at every switch.
    private var hinted: [RestoreRules.Key: (app: NSRunningApplication, launched: Date?)] = [:]

    /// True once per rule and process.
    func shouldHint(_ rule: DurableLink, _ process: NSRunningApplication) -> Bool {
        let key = RestoreRules.Key(rule.app)
        if let entry = hinted[key], entry.app.isEqual(process), entry.launched == process.launchDate { return false }
        hinted[key] = (process, process.launchDate)
        return true
    }
}

extension AppDelegate {
    struct RestoreResult: Equatable {
        var linked: [String] = []
        /// Already linked, but not shared as saved. Sharing is never widened silently.
        var differing: [String] = []
        var failed: [String] = []
        /// Several windows. Only the user can say which one the rule means.
        var ambiguous: [String] = []
    }

    /// Any difference means that the user, a display or another instance changed something meanwhile.
    struct RestoreContext: Equatable {
        let visit: UUID, project: UUID, revision: Int64
        let manual: UInt64, display: UInt64, drag: UInt64
    }

    /// Nil while Reprise is busy or lacks access. Nothing is linked in that case.
    func restoreContext() -> RestoreContext? {
        guard let desktop, ManagedWindow.trusted, !opening, !modal else { return nil }
        return RestoreContext(visit: desktop.visit, project: desktop.active.id, revision: desktop.revision,
                              manual: desktop.manualGeneration, display: displayGeneration,
                              drag: drag.dragGeneration)
    }

    static func restoreSummary(_ result: RestoreResult) -> String? {
        var parts: [String] = []
        if !result.linked.isEmpty {
            parts.append("Återkopplade \(result.linked.joined(separator: ", ")).")
        }
        if !result.differing.isEmpty {
            parts.append("\(result.differing.joined(separator: ", ")) är redan kopplat utan den sparade delningen. "
                + "Granska den under Sparade fönsterkopplingar.")
        }
        if !result.failed.isEmpty {
            parts.append("Kunde inte bekräfta \(result.failed.joined(separator: ", ")). Regeln finns kvar.")
        }
        if !result.ambiguous.isEmpty {
            parts.append("Flera fönster är öppna i \(result.ambiguous.joined(separator: ", ")). Välj rätt fönster och "
                + "sedan Koppla valt fönster under Sparade fönsterkopplingar.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Call after startup, a completed workspace change and an app launch by the resume feature.
    /// A new call replaces the pass in progress. Apps are never opened from here.
    func restoreLinksIfNeeded(service: RestoreService = .shared) {
        guard let desktop else { return }
        service.cancel()
        let visit = desktop.visit
        let project = desktop.active.id
        let display = displayGeneration
        let rules: [DurableLink]
        do {
            rules = RestoreRules.eligible(try service.store.load(), active: project,
                                          known: Set(desktop.book.projects.map(\.id)))
        } catch {
            inform("Sparade fönsterkopplingar kunde inte läsas säkert. Inga fönster kopplades.")
            return
        }
        guard !rules.isEmpty else { return }
        service.start { [weak self] in
            guard let self else { return }
            let current: @MainActor () -> Bool = {
                !Task.isCancelled && self.desktop.visit == visit && self.desktop.active.id == project
                    && self.displayGeneration == display
            }
            var result = RestoreResult()
            let ordered = RestorePace.ordered(rules) { rule in
                NSRunningApplication.runningApplications(withBundleIdentifier: rule.app.bundleID)
                    .contains { RestorePace.launching($0.launchDate) }
            }
            for rule in ordered {
                guard current() else { return }
                // Nothing to wait for unless exactly one ordinary copy is running.
                guard !self.desktop.wasRemoved(rule.app.bundleID, from: rule.app.workspace),
                      let process = self.restoreProcess(rule.app.bundleID),
                      !service.isSettled(rule, process) else { continue }
                guard await self.waitUntilIdle(current) else { return }
                await self.restore(rule, process: process, service: service, current: current, result: &result)
            }
            if current(), let text = Self.restoreSummary(result) { self.inform(text) }
        }
    }

    /// A switch may also open an Edge window. Wait for it within the usual limit.
    private func waitUntilIdle(_ current: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<ResumeBinding.attempts {
            guard current(), ManagedWindow.trusted else { return false }
            if restoreContext() != nil { return true }
            do { try await Task.sleep(for: ResumeBinding.interval) } catch { return false }
        }
        return false
    }

    /// The only running copy, from the only installed copy in the application folders. An app directly in
    /// the Applications folder is compared only with other copies there.
    func restoreProcess(_ bundleID: String) -> NSRunningApplication? {
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard copies.count == 1, let app = copies.first, app.bundleIdentifier == bundleID,
              LinkPolicy.allows(bundleID), !app.isTerminated, app.launchDate != nil,
              app.activationPolicy == .regular, let url = app.bundleURL,
              LinkPolicy.isStandardLocation(url) else { return nil }
        let direct = ResumePolicy.isStandardLocation(url)
        let installed = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID)
            .filter { direct ? ResumePolicy.isStandardLocation($0) : LinkPolicy.isStandardLocation($0) }
        return Set(installed.map(\.path)) == [url.path] ? app : nil
    }

    static func verifyRestore(_ app: LinkApp, process: NSRunningApplication) async throws {
        guard let url = process.bundleURL else { throw ResumeFailure.linkLocation }
        let pid = process.processIdentifier
        try await Task.detached(priority: .userInitiated) {
            _ = try ResumeSignature.verify(app, at: url)
            try ResumeSignature.verifyRunning(app, pid: pid)
        }.value
    }

    private func restore(_ rule: DurableLink, process: NSRunningApplication, service: RestoreService,
                         current: @escaping @MainActor () -> Bool, result: inout RestoreResult) async {
        let id = rule.app.bundleID
        // The rule's owner, which need not be the active workspace.
        let owner = rule.app.workspace
        let plan = RestoreRules.plan(rule, known: Set(desktop.book.projects.map(\.id)))
        if let window = desktop.linkedWindow(in: process) {
            let differs = desktop.sharing(for: window).map {
                $0.owner == owner && !$0.pinned && !plan.shares.isEmpty
                    && ($0.workspaces != plan.shares || $0.zones != plan.zones)
            } == true
            // Only the owner's workspace can review the difference, so leave the notice for it.
            guard !differs || owner == desktop.active.id else { return }
            service.settle(rule, process)
            if differs { result.differing.append(window.appName) }
            return
        }
        // Skip before the signature check, which can take seconds. The rule is not settled.
        guard !RestorePace.concealed(process), let context = restoreContext() else { return }
        do { try await Self.verifyRestore(rule.app, process: process) }
        catch {
            guard current() else { return }
            // Report a mismatch once per process instead of at every switch.
            service.settle(rule, process)
            result.failed.append(id)
            return
        }
        let deadline = ContinuousClock.now + ResumeBinding.limit
        let valid: @MainActor () -> Bool = {
            guard current(), ContinuousClock.now < deadline, !process.isTerminated,
                  self.restoreContext() == context else { return false }
            let copies = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            return copies.count == 1 && copies[0].isEqual(process)
        }
        let pace = RestorePace()
        guard let window = await ResumeBinding.settle(
            valid: valid, look: {
                pace.check(ManagedWindow.soleWindow(in: process),
                           launching: RestorePace.launching(process.launchDate),
                           concealed: { RestorePace.concealed(process) })
            },
            same: { $0.same(as: $1) }, pause: { try await Task.sleep(for: ResumeBinding.interval) }
        ) else {
            if pace.several, valid(), service.shouldHint(rule, process) { result.ambiguous.append(id) }
            return
        }
        // No suspension from here on. A pressed button may be an unfinished move.
        do {
            try desktop.restoreLink(window, plan: plan, owner: owner) {
                guard NSEvent.pressedMouseButtons & 1 == 0,
                      !desktop.wasRemoved(id, from: owner),
                      // The rule may have been forgotten or replaced meanwhile.
                      try service.store.load().contains(rule),
                      case .ready(let last) = ManagedWindow.soleWindow(in: process), last.same(as: window)
                else { throw Desktop.Problem.changed }
                try desktop.confirmCatalogue()
                guard valid() else { throw Desktop.Problem.changed }
            }
        } catch { return }
        service.settle(rule, process)
        result.linked.append(window.appName)
    }
}

// MARK: - Menu

extension AppDelegate {
    static var restoreLimits: String {
        """
        När du själv kopplar, delar eller flyttar ett fönster, eller väljer en zon för det, sparas det direkt. Det \
        gäller signerade appar i mapparna för program, också Apples. Edge sparas inte så, eftersom Reprise inte kan se \
        vilken profil ett fönster har. Fästa fönster sparas inte.

        En app har en sparad koppling. Kopplar du appen på en arbetsyta till läggs den till i samma koppling. Har appen \
        flera kopplade fönster med olika delning är den första sparade kopplingen kvar.

        Kopplar du loss fönstret glöms kopplingen och valet att öppna appen på arbetsytan. Stänger du bara fönstret \
        eller appen finns kopplingen kvar.

        När Reprise har startats om och du är på arbetsytan, eller på en som fönstret delas med, kan fönstret kopplas igen, med sparad delning och valda \
        zoner. Appen måste redan vara igång och visa exakt ett vanligt fönster. Det kan visa ett annat dokument än i \
        dag. Om något är oklart kopplas inget, och regeln finns kvar. Har appen flera fönster väljer du rätt fönster \
        och sedan Koppla valt fönster i den här menyn.

        Fönstret flyttas inte och får inte fokus när det kopplas. Valda zoner används vid nästa byte av arbetsyta.
        """
    }

    /// Browsing the menu reads the saved rules but never verifies an app or changes a link.
    func addRestoreMenu(to menu: NSMenu, front: ManagedWindow?) {
        addRestoreMenu(to: menu, front: front, service: .shared)
    }

    func addRestoreMenu(to menu: NSMenu, front: ManagedWindow?, service: RestoreService) {
        guard let desktop else { return }
        let project = desktop.active
        let section = submenu("Sparade fönsterkopplingar", in: menu)
        let rules: [DurableLink]
        do { rules = try service.store.load() }
        catch {
            add("Kopplingarna kunde inte läsas säkert", to: section) { _ in }.isEnabled = false
            return
        }
        let ready = !opening && !modal
        if let front, let app = restoreCandidate(front), let id = app.bundleIdentifier,
           let live = desktop.sharing(for: front) {
            let known = Set(desktop.book.projects.map(\.id))
            let saved = rules.first { $0.app.workspace == project.id && $0.app.bundleID == id }
            let same = saved.map { $0.shares == live.workspaces && $0.zones == live.zones } == true
            let title = same ? "\(front.appName) är redan sparat"
                : saved == nil ? "Kom ihåg \(front.appName) på \(project.name)…"
                : "Uppdatera regeln för \(front.appName)…"
            // A rule that could not follow a move or an ended share can be approved again in this run.
            let blocked = desktop.wasRemoved(id, from: project.id)
            add(same && blocked ? "Spara \(front.appName) på nytt…" : title, to: section) {
                try $0.saveRestore(front, service: service)
            }.isEnabled = ready && (!same || blocked)
            if let saved, !same {
                let plan = RestoreRules.plan(saved, known: known)
                if plan.shares != live.workspaces || plan.zones != live.zones {
                    add("Använd sparad delning för \(front.appName)…", to: section) {
                        try $0.applySavedRestore(saved, to: front, service: service)
                    }.isEnabled = ready
                }
            }
        } else if let front, let found = resolvableLink(front, in: rules) {
            let row = add("Koppla valt fönster i \(front.appName)…", to: section) {
                try $0.resolveLink(found.rule, to: front, service: service)
            }
            row.isEnabled = ready && ManagedWindow.trusted
            let owner = desktop.book.projects.first { $0.id == found.rule.app.workspace }?.name ?? project.name
            row.toolTip = "Kopplar fönstret i fokus till \(owner) med sparad delning och sparade zoner."
        } else {
            let row = add("Välj en kopplad app för att spara den", to: section) { _ in }
            row.isEnabled = false
            row.toolTip = "Koppla först appens fönster till arbetsytan. Fönstret får inte vara fäst."
        }
        if !rules.isEmpty { section.addItem(.separator()) }
        for rule in rules {
            // Rules of removed workspaces stay listed, so they can always be withdrawn.
            let name = desktop.book.projects.first { $0.id == rule.app.workspace }?.name ?? "Borttagen arbetsyta"
            add("Glöm \(rule.app.bundleID) · \(name)…", to: section) { owner in
                guard owner.prompt("Glöm den sparade kopplingen?",
                                   message: "\(rule.app.bundleID) kopplas inte längre automatiskt till \(name). Appen och dess nuvarande fönster lämnas orörda.",
                                   button: "Glöm", cancel: true, destructive: true) != nil else { return }
                try AppDelegate.forgetRestore(rule, service: service)
                owner.inform("Den sparade kopplingen är borttagen.")
            }.isEnabled = ready
        }
        section.addItem(.separator())
        add("Så fungerar det…", to: section) { owner in
            _ = owner.prompt("Sparade fönsterkopplingar", message: Self.restoreLimits, button: "OK")
        }.isEnabled = ready
    }

    static func forgetRestore(_ rule: DurableLink, service: RestoreService) throws {
        let current = try service.store.load()
        try service.store.save(RestoreRules.removing(rule, from: current), replacing: current)
    }

    /// The exact process behind an unpinned window owned by the active workspace.
    private func restoreCandidate(_ window: ManagedWindow) -> NSRunningApplication? {
        guard desktop.pinCandidate(for: window)?.pinned == false,
              let app = NSWorkspace.shared.runningApplications.first(where: { window.belongs(to: $0) }),
              let id = app.bundleIdentifier, restoreProcess(id)?.isEqual(app) == true else { return nil }
        return app
    }

    private func saveRestore(_ window: ManagedWindow, service: RestoreService) throws {
        let project = desktop.active
        let visit = desktop.visit
        let revision = desktop.revision
        guard let app = restoreCandidate(window), let id = app.bundleIdentifier, let url = app.bundleURL,
              let live = desktop.sharing(for: window), live.owner == project.id
        else { throw Desktop.Problem.changed }
        let plan = RestoreRules.Plan(shares: live.workspaces, zones: live.zones)
        let names = desktop.book.projects.filter { plan.shares.contains($0.id) }.map(\.name)
        let scope = names.isEmpty ? "Fönstret delas inte med andra arbetsytor."
            : "Delas med \(names.joined(separator: ", ")). Antal valda zoner: \(plan.zones.count)."
        guard prompt("Kom ihåg \(window.appName) på \(project.name)?",
                     message: scope + "\n\n" + Self.restoreLimits
                         + "\n\nReprise sparar arbetsytornas ID, \(id), appens signaturidentitet samt valda zoners skärm-ID och layout på den här datorn. Fönstertitlar och dokument sparas inte.",
                     button: "Spara", cancel: true) != nil else { return }
        inform("Kontrollerar appens signatur…")
        let workspace = project.id
        let pid = app.processIdentifier
        Task { @MainActor [weak self] in
            let captured: Swift.Result<LinkApp, any Error>
            do {
                captured = .success(try await Task.detached(priority: .userInitiated) {
                    try ResumeSignature.capture(LinkApp.self, workspace: workspace, bundleID: id, at: url, pid: pid)
                }.value)
            } catch { captured = .failure(error) }
            guard let self else { return }
            self.perform {
                let approved = try captured.get()
                // The approval covers this process and exactly the sharing that was shown.
                guard self.desktop.visit == visit, self.desktop.revision == revision,
                      self.restoreCandidate(window)?.isEqual(app) == true,
                      let now = self.desktop.sharing(for: window),
                      RestoreRules.Plan(shares: now.workspaces, zones: now.zones) == plan
                else { throw Desktop.Problem.changed }
                try self.desktop.confirmCatalogue()
                guard let rule = DurableLink(app: approved, shares: plan.shares, zones: plan.zones)
                else { throw RestoreFailure.invalid }
                let projects = self.desktop.book.projects
                let current = try service.store.load()
                let known = Set(projects.map(\.id))
                if let other = RestoreRules.conflict(approved, in: current, known: known) {
                    throw RestoreFailure.conflict(projects.first { $0.id == other }?.name ?? "en annan arbetsyta")
                }
                try service.store.save(RestoreRules.adding(rule, to: current, known: known), replacing: current)
                self.desktop.allowRestoring(id, in: workspace)
                service.settle(rule, app)
                self.inform("Kopplingen för \(window.appName) är sparad på \(project.name).")
            }
        }
    }

    private func applySavedRestore(_ rule: DurableLink, to window: ManagedWindow, service: RestoreService) throws {
        let projects = desktop.book.projects
        let plan = RestoreRules.plan(rule, known: Set(projects.map(\.id)))
        let names = projects.filter { plan.shares.contains($0.id) }.map(\.name)
        let scope = names.isEmpty ? "Fönstret slutar delas med andra arbetsytor."
            : "Fönstret delas med \(names.joined(separator: ", ")). Antal valda zoner: \(plan.zones.count)."
        guard prompt("Använd sparad delning för \(window.appName)?",
                     message: scope + " Nuvarande delning och zonval ersätts. Fönstret flyttas inte nu.",
                     button: "Använd", cancel: true) != nil else { return }
        guard let context = restoreContext(), let app = restoreCandidate(window),
              app.bundleIdentifier == rule.app.bundleID else { throw Desktop.Problem.changed }
        Task { @MainActor [weak self] in
            let verified: Swift.Result<Void, any Error>
            do { verified = .success(try await Self.verifyRestore(rule.app, process: app)) }
            catch { verified = .failure(error) }
            guard let self else { return }
            self.perform {
                try verified.get()
                try self.desktop.applySavedSharing(plan, to: window, project: rule.app.workspace) {
                    guard try service.store.load().contains(rule),
                          self.restoreCandidate(window)?.isEqual(app) == true
                    else { throw Desktop.Problem.changed }
                    try self.desktop.confirmCatalogue()
                    guard self.restoreContext() == context else { throw Desktop.Problem.changed }
                }
                self.desktop.allowRestoring(rule.app.bundleID, in: rule.app.workspace)
                self.inform("Den sparade delningen används för \(window.appName).")
            }
        }
    }
}
