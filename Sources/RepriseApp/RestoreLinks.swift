import AppKit
import RepriseCore
import RepriseMac

/// Pure decisions about saved links. Nothing here reads a window or a process.
enum RestoreRules {
    struct Plan: Equatable, Sendable {
        let workspaces: Set<UUID>
        let zones: [UUID: SharedZone]

        func removing(_ ids: Set<UUID>) -> Plan {
            Plan(workspaces: workspaces.subtracting(ids), zones: zones.filter { !ids.contains($0.key) })
        }
    }

    struct Key: Hashable, Sendable {
        let workspace: UUID
        let app: AppKey
    }

    /// Drops legacy links whose bundle identifier now has an exact rule for the sole installed copy.
    static func effective(_ rules: [DurableLink], soleKey: (String) -> AppKey?) -> [DurableLink] {
        let exact = Set(rules.map(\.key).filter { !$0.isLegacy })
        return rules.filter { rule in
            guard rule.key.isLegacy else { return true }
            guard let sole = soleKey(rule.app.bundleID) else { return true }
            return !exact.contains(sole)
        }
    }

    /// Links to the active workspace first. `everywhere` also includes apps that belong only elsewhere, so
    /// they are hidden and shown with their own workspaces from the first switch.
    static func eligible(_ rules: [DurableLink], active: UUID, known: Set<UUID>, everywhere: Bool) -> [DurableLink] {
        guard known.contains(active) else { return [] }
        let here = rules.filter { $0.workspaces.contains(active) }
        guard everywhere else { return here }
        return here + rules.filter { !$0.workspaces.contains(active) && !$0.workspaces.isDisjoint(with: known) }
    }

    /// Removed workspaces are ignored.
    static func plan(_ rule: DurableLink, known: Set<UUID>) -> Plan {
        Plan(workspaces: rule.workspaces, zones: rule.zones).removing(rule.workspaces.subtracting(known))
    }

    /// Whether a rule needs another attempt, because Reprise became busy, the screen was locked or something changed in
    /// the middle of this one. Everything else waits for the next start, switch or app launch.
    static func isUnfinished(_ code: RestoreCode, busy: Bool, changed: Bool) -> Bool {
        switch code {
        case .busy, .interrupted, .refused: busy || changed
        // Without answers from macOS the app only seems to have no window.
        case .noWindow, .concealed: busy
        default: false
        }
    }

    /// What an unlinked window gets when it is linked in `active`. Only the app's sole window can stand for
    /// everything saved. Any other window gets this workspace and its zone.
    static func joining(_ rule: DurableLink?, active: UUID, sole: Bool, known: Set<UUID>) -> Plan {
        guard let rule else { return Plan(workspaces: [active], zones: [:]) }
        let saved = plan(rule, known: known)
        let workspaces = sole ? saved.workspaces.union([active]) : [active]
        return Plan(workspaces: workspaces, zones: saved.zones.filter { workspaces.contains($0.key) })
    }
}

/// Running copies of a linked app. The projects' own Edge windows are separate processes with the same identifier,
/// and never count as the ordinary Edge.
@MainActor
enum LinkedCopies {
    private static let browser = "com.microsoft.edgemac"
    static var isolated: @MainActor () -> Set<pid_t> = { [] }

    static func running(_ bundleID: String) -> [NSRunningApplication] {
        running(key: .legacy(bundleID))
    }

    static func running(for app: LinkApp, home: String = LinkPolicy.home) -> [NSRunningApplication] {
        running(key: app.appKey, home: home)
    }

    static func running(key: AppKey, home: String = LinkPolicy.home) -> [NSRunningApplication] {
        let all = NSRunningApplication.runningApplications(withBundleIdentifier: key.bundleID)
        return matching(all, key: key, isolated: isolated, pid: \.processIdentifier) {
            AppKey.forProcess($0, home: home)
        }
    }

    private static func matching<App>(_ all: [App], key: AppKey, isolated: () -> Set<pid_t>,
                                      pid: (App) -> pid_t, identity: (App) -> AppKey?) -> [App] {
        let copies = ordinary(all, of: key.bundleID, isolated: isolated, pid: pid)
        return key.isLegacy ? copies : copies.filter { identity($0) == key }
    }

    /// The caller supplies canonical locations for copies with the same bundle identifier.
    static func running<App>(all: [App], key: AppKey, isolated: () -> Set<pid_t>,
                             pid: (App) -> pid_t, bundlePath: (App) -> String?) -> [App] {
        matching(all, key: key, isolated: isolated, pid: pid) { app in
            bundlePath(app).map { AppKey(bundleID: key.bundleID, location: $0) }
        }
    }

    /// Looks for project browsers only when Edge itself is concerned and running.
    static func ordinary<App>(_ all: [App], of bundleID: String, isolated: () -> Set<pid_t>,
                              pid: (App) -> pid_t) -> [App] {
        guard bundleID.lowercased() == browser, !all.isEmpty else { return all }
        let isolated = isolated()
        return all.filter { !isolated.contains(pid($0)) }
    }

    /// LaunchServices can redirect an open request to a sibling installation or a project's own Edge.
    static func needsNewInstance(for app: LinkApp, home: String = LinkPolicy.home) -> Bool {
        let all = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
        return !all.isEmpty && matching(all, key: app.appKey, isolated: isolated, pid: \.processIdentifier) {
            AppKey.forProcess($0, home: home)
        }.isEmpty
    }

    static func needsNewInstance<App>(all: [App], key: AppKey, isolated: () -> Set<pid_t>,
                                      pid: (App) -> pid_t, bundlePath: (App) -> String?) -> Bool {
        !all.isEmpty && running(all: all, key: key, isolated: isolated, pid: pid, bundlePath: bundlePath).isEmpty
    }

    /// Only look up installations if a legacy entry could actually match this process.
    static func matches(_ key: AppKey, pid: pid_t, contains: (AppKey) -> Bool,
                        sole: (String) -> AppKey? = { ResumeRunner.soleKey(for: $0) }) -> Bool {
        guard !key.isLegacy, contains(key) || (contains(.legacy(key.bundleID)) && sole(key.bundleID) == key)
        else { return false }
        return key.bundleID.lowercased() != browser || !isolated().contains(pid)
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
        ManagedWindow.conceals(app) || ManagedWindow.everyWindowMinimized(in: app)
    }
}

/// Holds the current pass and what this run has already settled. Rules themselves stay on disk.
@MainActor
final class RestoreService {
    static let shared = RestoreService(store: DurableStore(
        directory: URL.applicationSupportDirectory.appendingPathComponent("Reprise", isDirectory: true)))

    let store: DurableStore
    private var task: Task<Void, Never>?
    // One settled process per app. A relaunched app is a new process and gets a new attempt.
    private var settled: [AppKey: (app: NSRunningApplication, launched: Date?)] = [:]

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
        guard let entry = settled[rule.key] else { return false }
        return entry.app.isEqual(process) && entry.launched == ProcessStart.of(process)
    }

    func settle(_ rule: DurableLink, _ process: NSRunningApplication) {
        settled[rule.key] = (process, ProcessStart.of(process))
    }

    /// The only window of each app that was put away at the start, before its link was restored.
    private var away: [(app: NSRunningApplication, launched: Date?, window: ManagedWindow)] = []

    func putAway(_ window: ManagedWindow, of app: NSRunningApplication) {
        away.removeAll { $0.app.isEqual(app) || $0.app.isTerminated }
        away.append((app, ProcessStart.of(app), window))
    }

    /// At most once. Whatever happens then, the ordinary rules apply afterwards.
    func takeAway(in app: NSRunningApplication) -> ManagedWindow? {
        guard let index = away.firstIndex(where: { $0.app.isEqual(app) }) else { return nil }
        let entry = away.remove(at: index)
        return entry.launched == ProcessStart.of(app) && !entry.window.closed ? entry.window : nil
    }

    // Ambiguity never settles a rule, so the hint needs its own memory to avoid repeating at every switch.
    private var hinted: [AppKey: (app: NSRunningApplication, launched: Date?)] = [:]

    /// True once per rule and process.
    func shouldHint(_ rule: DurableLink, _ process: NSRunningApplication) -> Bool {
        let key = rule.key
        let launched = ProcessStart.of(process)
        if let entry = hinted[key], entry.app.isEqual(process), entry.launched == launched { return false }
        hinted[key] = (process, launched)
        return true
    }
}

extension AppDelegate {
    struct RestoreResult: Equatable {
        var linked: [String] = []
        var failed: [String] = []
        /// Several windows. Only the user can say which one the rule means.
        var ambiguous: [String] = []
    }

    /// Any difference means that the user, a display, the Space or another instance changed something meanwhile.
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

    /// A warning when a saved link could not be confirmed, or when the user has to pick one of several windows.
    static func restoreKind(_ result: RestoreResult) -> StatusNotice.Kind {
        result.failed.isEmpty && result.ambiguous.isEmpty ? .neutral : .warning
    }

    static func restoreSummary(_ result: RestoreResult, automatic: Bool) -> String? {
        var parts: [String] = []
        if !result.linked.isEmpty {
            parts.append("Återkopplade \(result.linked.joined(separator: ", ")).")
        }
        if !result.failed.isEmpty {
            parts.append("Kunde inte bekräfta \(result.failed.joined(separator: ", ")). Kopplingen finns kvar.")
        }
        if !result.ambiguous.isEmpty {
            parts.append("Flera fönster är öppna i \(result.ambiguous.joined(separator: ", ")). "
                + (automatic ? "Ta fram det som hör hit, så kopplas det."
                    : "Välj det som hör hit och använd Koppla eller lossa fönster."))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Call after startup, a completed workspace change and an app launch.
    /// A new call replaces the pass in progress. Apps are never opened from here.
    func restoreLinksIfNeeded(service: RestoreService = .shared) {
        guard let desktop else { return }
        service.cancel()
        leftoverRetry?.cancel()
        let visit = desktop.visit
        let project = desktop.active.id
        // Another Space does not end the pass. Only the look in progress is made again, through `RestoreContext`.
        let display = screenGeneration
        let rules: [DurableLink]
        do {
            let loaded = RestoreRules.effective(try service.store.load(), soleKey: ResumeRunner.soleKey)
            rules = RestoreRules.eligible(loaded, active: project,
                                          known: Set(desktop.book.projects.map(\.id)),
                                          everywhere: desktop.linksAutomatically)
        } catch {
            leftovers?.end(.unreadable)
            leftovers = nil
            notedLinks = nil
            inform("Sparade fönsterkopplingar kunde inte läsas säkert. Inga fönster kopplades.", .failure)
            return
        }
        guard !rules.isEmpty || startsUp else {
            sawSavedLinks = true
            return
        }
        service.start { [weak self] in
            guard let self else { return }
            let current: @MainActor () -> Bool = {
                !Task.isCancelled && self.desktop.visit == visit && self.desktop.active.id == project
                    && self.screenGeneration == display
            }
            var result = RestoreResult()
            var unfinished = false
            // A newer pass tries by itself, and so does the one that follows when access has been granted. The schedule
            // waits until Reprise is no longer busy and the screen is unlocked.
            defer {
                if !Task.isCancelled, ManagedWindow.trusted {
                    if unfinished || self.screenGeneration != display { self.requestRestore() }
                    self.retryLeftovers()
                }
            }
            if self.startsUp, await self.waitUntilIdle(current) { self.restoreAfterQuit(before: rules) }
            let noted = self.leftovers?.pids ?? []
            // Apps whose windows wait to be put away come first, so that they are not left in view.
            let first = noted.isEmpty ? rules : RestorePace.ordered(rules) { rule in
                !LinkedCopies.running(for: rule.app).contains { noted.contains($0.processIdentifier) }
            }
            let ordered = RestorePace.ordered(first) { rule in
                LinkedCopies.running(for: rule.app)
                    .contains { RestorePace.launching(ProcessStart.of($0)) }
            }
            for (index, rule) in ordered.enumerated() {
                guard current() else { return }
                defer {
                    if self.startsUp, current(), self.restoreContext() != nil {
                        self.restoreAfterQuit(before: Array(ordered[(index + 1)...]))
                    }
                }
                // Nothing to wait for unless exactly one ordinary copy is running.
                guard let process = self.restoreProcess(for: rule.app, onlyInstalled: false) else {
                    self.automaticLinks.count(self.restoreObstacle(for: rule.app), for: rule.key.dialKey)
                    continue
                }
                guard !service.isSettled(rule, process) else { continue }
                guard !ResumeService.shared.isOpening(process) else {
                    self.automaticLinks.count(.opening, for: rule.key.dialKey)
                    continue
                }
                guard await self.waitUntilIdle(current) else {
                    self.automaticLinks.count(current() ? .busy : .interrupted, for: rule.key.dialKey)
                    unfinished = true
                    return
                }
                let context = self.restoreContext()
                let code = await self.restore(rule, process: process, service: service, current: current, result: &result)
                self.automaticLinks.count(code, for: rule.key.dialKey)
                if RestoreRules.isUnfinished(code, busy: self.restoreState == .wait, changed: self.restoreContext() != context) {
                    unfinished = true
                }
            }
            if self.startsUp, await self.waitUntilIdle(current) { self.restoreAfterQuit() }
            // Every saved link has been looked at. From here on a switch treats an unlinked window as before, and
            // nothing more is added to what the start puts away. An attempt that was disturbed is made again
            // first, by the pass that the disturbance asks for.
            if !unfinished {
                self.sawSavedLinks = true
                self.closeLeftovers()
            }
            let texts = [Self.restoreSummary(result, automatic: self.desktop.linksAutomatically),
                         self.takePutAwayNotice()].compactMap { $0 }
            if current(), !texts.isEmpty { self.inform(texts.joined(separator: " "), Self.restoreKind(result)) }
        }
    }

    private func waitUntilIdle(_ current: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<ResumeBinding.attempts {
            guard current(), ManagedWindow.trusted else { return false }
            if restoreContext() != nil, !coversDesktop { return true }
            do { try await Task.sleep(for: ResumeBinding.interval) } catch { return false }
        }
        return false
    }

    /// Legacy links always need one installed copy. A bound link can restore an open window from
    /// its own location even when another copy is installed.
    func restoreProcess(for app: LinkApp, onlyInstalled: Bool = true) -> NSRunningApplication? {
        guard LinkPolicy.allows(app.bundleID),
              let process = Self.soleCopy(LinkedCopies.running(for: app), url: \.bundleURL, for: app,
                                          onlyInstalled: onlyInstalled, installed: { ResumeRunner.location(for: app) }),
              process.bundleIdentifier == app.bundleID, !process.isTerminated, ProcessStart.of(process) != nil,
              process.activationPolicy == .regular,
              app.isLegacy || AppKey.forProcess(process) == app.appKey else { return nil }
        return process
    }

    /// The running copies have already been filtered by the saved location, when present.
    static func soleCopy<App>(_ running: [App], url: (App) -> URL?, for app: LinkApp, onlyInstalled: Bool,
                              installed: () -> URL?) -> App? {
        guard running.count == 1, let process = running.first, let url = url(process),
              let resolved = LinkPolicy.resolved(url) else { return nil }
        if app.isLegacy {
            guard let sole = installed(), LinkPolicy.resolved(sole)?.path == resolved.path else { return nil }
        } else if onlyInstalled, installed()?.path != resolved.path {
            return nil
        }
        return process
    }

    /// Why `restoreProcess` finds nothing.
    private func restoreObstacle(for app: LinkApp) -> RestoreCode {
        switch LinkedCopies.running(for: app).count {
        case 0: .notRunning
        case 1: .location
        default: .copies
        }
    }

    static func verifyRestore(_ app: LinkApp, process: NSRunningApplication) async throws {
        guard let url = process.bundleURL else { throw ResumeFailure.location }
        let pid = process.processIdentifier
        try await ResumeSignature.run(key: "restore \(pid) " + url.path) {
            let target = try ResumeSignature.verify(app, at: url)
            try ResumeSignature.verifyRunning(app, pid: pid, at: target.url)
        }
    }

    private func restore(_ rule: DurableLink, process: NSRunningApplication, service: RestoreService,
                         current: @escaping @MainActor () -> Bool, result: inout RestoreResult) async -> RestoreCode {
        let id = rule.app.bundleID
        let plan = RestoreRules.plan(rule, known: Set(desktop.book.projects.map(\.id)))
            .removing(Set(desktop.book.projects.map(\.id).filter { desktop.wasRemoved(rule.key, from: $0) }))
        guard !plan.workspaces.isEmpty else { return .unlinked }
        // Live windows keep their own workspaces. The saved link is the union of them.
        if desktop.linkedWindow(in: process) != nil {
            service.settle(rule, process)
            return .alreadyLinked
        }
        if let window = service.takeAway(in: process) {
            return await restoreAway([window], rule, plan: plan, process: process, service: service, current: current,
                                     kept: window)
        }
        // A switch may have put the app's windows away as unlinked before this link had been looked at. They are
        // known by their handles, so they need not be in view.
        if let away = awayWindows(of: process, plan: plan) {
            return await restoreAway(away, rule, plan: plan, process: process, service: service, current: current)
        }
        // Skip before the signature check, which can take seconds. The rule is not settled.
        guard !RestorePace.concealed(process) else { return .concealed }
        guard let context = restoreContext() else { return .busy }
        do { try await Self.verifyRestore(rule.app, process: process) }
        catch {
            guard current() else { return .interrupted }
            // A check that ran out of time says nothing about the app. The rule stays open, and the next pass checks
            // again.
            guard ResumeFailure.settles(error) else { return .busy }
            // Report a mismatch once per process instead of at every switch.
            service.settle(rule, process)
            result.failed.append(id)
            return .signature
        }
        let deadline = ContinuousClock.now + ResumeBinding.limit
        let valid: @MainActor () -> Bool = {
            // Without answers from macOS the attempts would only be used up.
            guard current(), !self.coversDesktop, ContinuousClock.now < deadline, !process.isTerminated,
                  self.restoreContext() == context else { return false }
            return self.restoreProcess(for: rule.app, onlyInstalled: false)?.isEqual(process) == true
        }
        let pace = RestorePace()
        let sole = await ResumeBinding.settle(
            valid: valid, look: {
                pace.check(ManagedWindow.soleWindow(in: process),
                           launching: RestorePace.launching(ProcessStart.of(process)),
                           concealed: { RestorePace.concealed(process) })
            },
            same: { $0.same(as: $1) }, pause: { try await Task.sleep(for: ResumeBinding.interval) }
        )
        // A link that names one workspace needs no choice between windows: every window in view belongs there.
        // That also covers an app that shows surfaces which are no windows next to its one window, where the strict
        // look above never finds a single window.
        var several: [ManagedWindow]?
        if sole == nil, Self.linksEveryWindow(plan), valid(), !RestorePace.concealed(process),
           // An app without a window in view is not waited for.
           case .ready = Self.windowsInView(of: process) {
            several = await ResumeBinding.settle(
                attempts: Self.severalAttempts, valid: valid, look: { Self.windowsInView(of: process) },
                same: ResumeBinding.sameWindows, pause: { try await Task.sleep(for: ResumeBinding.interval) })
        }
        guard sole != nil || several != nil else {
            if pace.several, valid(), plan.workspaces.contains(desktop.active.id),
               service.shouldHint(rule, process) { result.ambiguous.append(process.localizedName ?? id) }
            return pace.several ? .several : valid() ? .noWindow : .interrupted
        }
        // No suspension from here on. A pressed button may be an unfinished move.
        let linked: [ManagedWindow]
        do {
            if let window = sole {
                try desktop.restoreLink(window, plan: plan) {
                    guard NSEvent.pressedMouseButtons & 1 == 0,
                          // The rule may have been forgotten or replaced meanwhile.
                          try service.store.load().contains(rule),
                          case .ready(let last) = ManagedWindow.soleWindow(in: process), last.same(as: window)
                    else { throw Desktop.Problem.changed }
                    try desktop.confirmCatalogue()
                    guard valid() else { throw Desktop.Problem.changed }
                }
                linked = [window]
            } else {
                let windows = several ?? []
                linked = try desktop.restoreSeveral(windows, plan: plan) {
                    guard NSEvent.pressedMouseButtons & 1 == 0, try service.store.load().contains(rule),
                          case .ready(let last) = Self.windowsInView(of: process),
                          ResumeBinding.sameWindows(last, windows) else { throw Desktop.Problem.changed }
                    try desktop.confirmCatalogue()
                    guard valid() else { throw Desktop.Problem.changed }
                }
            }
        } catch { return .refused }
        service.settle(rule, process)
        if plan.workspaces.contains(desktop.active.id) { result.linked.append(linked.first?.appName ?? id) }
        else { putAwayAtStart(linked) }
        return .linked
    }

    /// True if the saved link settles where every window of the app belongs.
    static func linksEveryWindow(_ plan: RestoreRules.Plan) -> Bool { plan.workspaces.count == 1 }

    /// Looks of the same windows in a row are required, so this allows for a window that opens meanwhile.
    static var severalAttempts: Int { 8 }

    /// The app's ordinary windows in view, front to back. Not one that is minimized, hidden, in full screen or on
    /// another Space, and no dialog. Nothing yet if the app did not answer in full.
    static func windowsInView(of process: NSRunningApplication) -> SoleWindow<[ManagedWindow]> {
        let open = ManagedWindow.openWindows(only: [process.processIdentifier])
        let found = open.found.filter { !$0.isModal }
        guard open.complete, open.silent.isEmpty, !found.isEmpty else { return .waiting }
        return .ready(found)
    }

    /// Windows that the start has just linked, none of them to the active workspace. They are put away under the
    /// rules for a start. One that cannot be told from another window now stays in view until the first switch.
    private func putAwayAtStart(_ windows: [ManagedWindow]) {
        guard let leftovers, leftovers.open, leftovers.visit == desktop.visit else { return }
        leftovers.add(desktop.numbersInView(of: windows).map(\.noted))
    }

    /// What a saved link can say about windows that Reprise has put away while they were unlinked. A link with one
    /// workspace speaks for them all. A link with several speaks only for the app's one and only window.
    /// `ordinary` counts every ordinary window of the app, also those that the user has put away, and is nil if the
    /// app did not answer. `open` is true if the window server still shows a window of the app on some Space.
    static func speaksForAway(away: Int, ordinary: Int?, workspaces: Int, open: Bool) -> Bool {
        guard away > 0, let ordinary, ordinary >= away else { return false }
        if workspaces == 1 { return true }
        return workspaces > 1 && away == 1 && ordinary == 1 && !open
    }

    private func awayWindows(of process: NSRunningApplication, plan: RestoreRules.Plan) -> [ManagedWindow]? {
        let away = desktop.putAwayWindows(of: process)
        guard !away.isEmpty else { return nil }
        let ordinary = ManagedWindow.ordinaryWindows(in: process)
        // Without an answer from the window server the app may have a window on another Space.
        let open = ManagedWindow.processesWithOpenWindows()?.contains(process.processIdentifier) ?? true
        guard Self.speaksForAway(away: away.count, ordinary: ordinary?.count, workspaces: plan.workspaces.count,
                                 open: open),
              // The main window first, so that it is the one that gets the zone.
              let ordered = ordinary?.filter({ window in away.contains { $0.same(as: window) } }),
              ordered.count == away.count else { return nil }
        return away.sorted { first, second in
            (ordered.firstIndex { $0.same(as: first) } ?? 0) < (ordered.firstIndex { $0.same(as: second) } ?? 0)
        }
    }
}

extension AppDelegate {
    /// Links windows that this run has put away while they were unlinked, and that are known by their handles: the
    /// app's only window, or every one of them when the link names a single workspace. `kept` is the window that
    /// the start itself put away, which is handed back for another attempt. The others are found again.
    private func restoreAway(_ windows: [ManagedWindow], _ rule: DurableLink, plan: RestoreRules.Plan,
                             process: NSRunningApplication, service: RestoreService,
                             current: @escaping @MainActor () -> Bool, kept: ManagedWindow? = nil) async -> RestoreCode {
        do {
            try await Self.verifyRestore(rule.app, process: process)
            guard current() else {
                // The user has moved on. The next pass tries again.
                if let kept { service.putAway(kept, of: process) }
                return .interrupted
            }
            try desktop.restoreAway(windows, plan: plan) {
                guard try service.store.load().contains(rule), !process.isTerminated, !windows.contains(where: \.closed),
                      restoreProcess(for: rule.app, onlyInstalled: false)?.isEqual(process) == true
                else { throw Desktop.Problem.changed }
                // The check of the signature takes time. The app may have got another window meanwhile, or the user
                // may have brought one of these back.
                if kept == nil {
                    guard let still = awayWindows(of: process, plan: plan), ResumeBinding.sameWindows(still, windows)
                    else { throw Desktop.Problem.changed }
                }
                try desktop.confirmCatalogue()
            }
            service.settle(rule, process)
            return .linked
        } catch {
            // The handle is good for another attempt if macOS did not answer because the screen was locked, or if
            // the signature check ran out of time. Windows without `kept` are found again by the next pass.
            if let kept, coversDesktop || !ResumeFailure.settles(error) { service.putAway(kept, of: process) }
            return ResumeFailure.settles(error) ? .refused : .busy
        }
    }
}

// MARK: - Menu

extension AppDelegate {
    static var restoreLimits: String {
        """
        Reprise sparar vilka arbetsytor en app hör till, och en zon för varje arbetsyta. Det sparas direkt när ett \
        fönster kopplas, flyttas eller placeras i en zon. Det gäller appar med giltig signatur i mapparna för program. \
        Dit räknas också Finder, systemets egna appar och appar som är signerade lokalt, som webbappar och egna byggen. \
        Fästa fönster sparas inte.

        Reprise skiljer appar med samma identifierare åt med hjälp av var de är installerade. En äldre koppling utan \
        sparad plats används bara om Reprise hittar en enda installation. Är kopplingen oklar kan du glömma den \
        här och koppla om appen.

        Edge fungerar som andra appar. Reprise skiljer inte på profiler, och när Edge öppnas väljer Edge själv profil. \
        Arbetsytans eget Edge-fönster är separat och sparas inte här.

        Flyttar du ett fönster fritt finns zonen kvar och används nästa gång du kommer till arbetsytan. Ändrar du måtten \
        i en layout följer zonen med. Ändrar du antalet zoner i någon kolumn behöver du välja zon igen.

        Ett kopplat fönster syns alltid på arbetsytan. Kopplar du loss det minimeras det, och minimerar du det eller \
        döljer appen kopplas det loss. Det gäller bara den arbetsyta du är på. Tar du fram fönstret igen kopplas det \
        igen. Stänger du bara fönstret eller appen finns kopplingen kvar.

        Byter du till en arbetsyta där en stängd app är kopplad öppnas appen och placeras i sin zon. Är den igång utan \
        fönster ber Reprise den om ett. Det stänger du av \
        med Öppna kopplade appar vid byte.

        När Reprise har startats om får de fönster som var kopplade tillbaka sina kopplingar, så länge deras appar har \
        varit igång hela tiden. Har en app startats om kopplas dess fönster igen om appen har exakt ett vanligt fönster, \
        eller om appen bara hör till en arbetsyta. Då kopplas alla dess synliga fönster dit. Fönstret kan visa ett annat \
        dokument än förut. Hör appen till flera arbetsytor och har flera fönster tar du fram rätt fönster på varje \
        arbetsyta. Är något oklart kopplas inget, och det sparade finns kvar.

        Fönster som bara hör till andra arbetsytor läggs undan när Reprise startar, och ett meddelande säger vilka. \
        Fönstret längst fram och appar som du har valt sedan starten lämnas kvar.
        """
    }

    /// One saved app on one workspace, as listed in the settings.
    struct SavedLink: Identifiable, Equatable {
        let key: AppKey
        let workspace: UUID
        let name: String
        let zone: Int?
        /// The user has unlinked the app here.
        let excluded: Bool
        let ambiguousLegacy: Bool
        var bundleID: String { key.bundleID }
        var id: String { key.dialKey + "|" + workspace.uuidString }
    }

    static func savedLinks(_ rules: [DurableLink], projects: [ProjectBook.Project],
                           soleLocation: (String) -> URL? = { ResumeRunner.location(of: $0) }) -> [SavedLink] {
        let exactIDs = Set(rules.filter { !$0.app.isLegacy }.map { $0.app.bundleID.lowercased() })
        return rules.flatMap { rule in
            let id = rule.app.bundleID.lowercased()
            let ambiguous = rule.app.isLegacy && (soleLocation(rule.app.bundleID) == nil || exactIDs.contains(id))
            // Removed workspaces stay listed, so their links can always be withdrawn.
            let removed = rule.workspaces.union(rule.excluded).subtracting(projects.map(\.id))
                .sorted { $0.uuidString < $1.uuidString }.map { ($0, "Borttagen arbetsyta") }
            return (projects.map { ($0.id, $0.name) } + removed).compactMap { workspace, name -> SavedLink? in
                let excluded = rule.excluded.contains(workspace)
                guard excluded || rule.workspaces.contains(workspace) else { return nil }
                return SavedLink(key: rule.key, workspace: workspace, name: name,
                                 zone: rule.zones[workspace].map { $0.index + 1 }, excluded: excluded,
                                 ambiguousLegacy: ambiguous)
            }
        }
    }

    func forgetSavedLink(_ link: SavedLink, app: String, service: RestoreService = .shared) throws {
        guard prompt("Glöm den sparade kopplingen?",
                     message: "\(app) hör inte längre till \(link.name). Appen och dess nuvarande fönster lämnas orörda.",
                     button: "Glöm", cancel: true, destructive: true) != nil else { return }
        try Self.forgetRestore(link.key, in: link.workspace, service: service)
        inform("Den sparade kopplingen är borttagen.", .done)
    }

    func allowSavedLink(_ link: SavedLink, app: String, service: RestoreService = .shared) throws {
        try Self.forgetRestore(link.key, in: link.workspace, service: service)
        desktop.allowRestoring(link.key, in: link.workspace)
        inform("\(app) kan kopplas till \(link.name) igen.", .done)
    }

    /// Removes a saved workspace or an earlier choice to keep the app out of it.
    static func forgetRestore(_ key: AppKey, in workspace: UUID, service: RestoreService) throws {
        try AutoLink(store: service.store).remove(key, from: workspace, excluding: false, legacyFallback: false)
    }
}
