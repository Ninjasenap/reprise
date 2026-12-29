import AppKit
import RepriseCore
import RepriseMac

/// Waits for one unambiguous window. Every wait is bounded and nothing is written here.
@MainActor
enum ResumeBinding {
    static let attempts = 25
    /// Apps that Reprise opens can need longer to show their first window.
    static let launchLimit = Duration.seconds(30)
    static let interval = Duration.milliseconds(400)
    static let limit = Duration.seconds(12)
    /// Consecutive looks at the same window, since an app may restore a second one shortly after.
    static let required = 3

    /// A launch date outside the request proves nothing about who started the process.
    nonisolated static func isNew(launched: Date?, requested: Date, now: Date) -> Bool {
        guard let launched else { return false }
        return launched >= requested && launched <= now
    }

    /// The same windows in any order, since the main window may change while an app starts.
    static func sameWindows(_ first: [ManagedWindow], _ second: [ManagedWindow]) -> Bool {
        first.count == second.count && first.allSatisfy { window in second.contains { $0.same(as: window) } }
    }

    static func settle<Handle>(
        attempts: Int = attempts, valid: @MainActor () -> Bool, look: @MainActor () -> SoleWindow<Handle>,
        same: @MainActor (Handle, Handle) -> Bool, pause: @MainActor () async throws -> Void
    ) async -> Handle? {
        var candidate: Handle?
        var seen = 0
        for _ in 0..<attempts {
            guard !Task.isCancelled, valid() else { return nil }
            let sight = look()
            // The look can block on another process.
            guard valid() else { return nil }
            switch sight {
            case .ambiguous: return nil
            case .waiting:
                candidate = nil
                seen = 0
            case .ready(let window):
                if let candidate, same(candidate, window) { seen += 1 } else {
                    candidate = window
                    seen = 1
                }
                if seen >= required { return candidate }
            }
            do { try await pause() } catch { return nil }
        }
        return nil
    }
}

/// Opens linked apps one at a time and links each one while the next is opening. Never activates an app. An app
/// that has been opened is linked to its workspace even if the user moves on, so cancelling only stops further ones.
@MainActor
final class ResumeRunner {
    struct Result: Equatable {
        var opened: [String] = []
        var linked: [String] = []
        /// Bundle identifiers.
        var failed: [String] = []
        /// Complete sentences for the user.
        var notes: [String] = []
    }

    /// Returns true only after the new process's windows have been linked.
    typealias Link = @MainActor (LinkApp, NSRunningApplication) async -> Bool

    /// How to open Edge. Other apps never get arguments.
    struct Launch: Equatable {
        var arguments: [String]
        var note: String?
    }

    /// Prevents a launch and says why.
    struct Refusal: Error { let text: String }

    typealias Prepare = @MainActor (LinkApp) throws -> Launch?

    private let running: @MainActor (String) -> Bool
    private let verify: @MainActor (LinkApp) async throws -> ResumeTarget
    private let open: @MainActor (LinkApp, ResumeTarget, Launch?) async throws -> NSRunningApplication?
    // An open request can outlive the workspace visit that started it.
    private var pending: Set<String> = []

    /// `open` returns the verified process only if it is provably new, otherwise nil.
    init(running: @escaping @MainActor (String) -> Bool,
         verify: @escaping @MainActor (LinkApp) async throws -> ResumeTarget,
         open: @escaping @MainActor (LinkApp, ResumeTarget, Launch?) async throws -> NSRunningApplication?) {
        self.running = running
        self.verify = verify
        self.open = open
    }

    /// True until the app has been opened and its windows linked, or that has been given up.
    func isPending(_ bundleID: String) -> Bool { pending.contains(bundleID.lowercased()) }

    /// `wanted` is asked again before opening and linking, since the user may unlink the app meanwhile. `prepare`
    /// runs last before the request.
    func run(_ apps: [LinkApp], stillCurrent: @escaping @MainActor () -> Bool,
             wanted: @escaping @MainActor (LinkApp) -> Bool = { _ in true }, prepare: Prepare = { _ in nil },
             link: @escaping Link) async -> Result {
        var result = Result()
        var links: [(name: String, task: Task<Bool, Never>)] = []
        for app in apps {
            guard !Task.isCancelled, stillCurrent() else { break }
            let key = app.bundleID.lowercased()
            guard !running(app.bundleID), wanted(app), pending.insert(key).inserted else { continue }
            var linking = false
            defer { if !linking { pending.remove(key) } }
            do {
                let target = try await verify(app)
                // Verification can take seconds. Check scope and duplicates again before the request.
                guard !Task.isCancelled, stillCurrent() else { break }
                guard !running(app.bundleID), wanted(app) else { continue }
                let launch = try prepare(app)
                let process = try await open(app, target, launch)
                result.opened.append(target.name)
                if let note = launch?.note { result.notes.append(note) }
                guard let process, wanted(app) else { continue }
                linking = true
                links.append((target.name, Task { @MainActor in
                    defer { self.pending.remove(key) }
                    return await link(app, process)
                }))
            } catch let refusal as Refusal {
                result.notes.append(refusal.text)
            } catch {
                result.failed.append(app.bundleID)
            }
        }
        for (name, task) in links {
            if await task.value { result.linked.append(name) }
        }
        return result
    }

    /// The only installed copy in the application folders. A copy directly in Applications is compared only with
    /// others there, as when a window is linked again.
    static func location(of bundleID: String) -> URL? {
        let all = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID)
        let direct = all.filter(ResumePolicy.isStandardLocation)
        let found = direct.isEmpty ? all.filter { LinkPolicy.isStandardLocation($0) } : direct
        return Set(found.map(\.path)).count == 1 ? found.first : nil
    }

    static func live() -> ResumeRunner {
        ResumeRunner(running: { id in
            !LinkedCopies.running(id).isEmpty
        }, verify: { app in
            guard let url = location(of: app.bundleID) else { throw ResumeFailure.location }
            return try await Task.detached(priority: .userInitiated) {
                try ResumeSignature.verify(app, at: url)
            }.value
        }, open: { app, target, launch in
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.addsToRecentItems = false
            config.promptsUserIfNeeded = false
            // Prefer any copy that started meanwhile to a second instance. It is verified below.
            config.createsNewApplicationInstance = false
            config.allowsRunningApplicationSubstitution = true
            if let launch {
                // A project's own Edge may be running. LaunchServices would reuse it and drop the arguments.
                config.createsNewApplicationInstance = true
                config.allowsRunningApplicationSubstitution = false
                config.arguments = launch.arguments
            }
            guard try ResumeSignature.stamp(target.url, executable: target.executable) == target.stamp
            else { throw ResumeFailure.identity }
            let absent = LinkedCopies.running(app.bundleID).isEmpty
            let requested = Date()
            let opened = try await NSWorkspace.shared.openApplication(at: target.url, configuration: config)
            let pid = opened.processIdentifier
            guard !opened.isTerminated, opened.bundleIdentifier == app.bundleID,
                  opened.bundleURL?.path == target.url.path else { throw ResumeFailure.launch }
            try await Task.detached(priority: .userInitiated) {
                try ResumeSignature.verifyRunning(app, pid: pid)
            }.value
            guard absent, !opened.isTerminated, opened.processIdentifier == pid,
                  ResumeBinding.isNew(launched: opened.launchDate, requested: requested, now: Date())
            else { return nil }
            return opened
        })
    }
}

/// Merges requests to restore window links into one attempt after the latest requested delay.
@MainActor
final class RestoreSchedule {
    enum State { case ready, wait, drop }

    private let poll: Duration
    private let state: @MainActor () -> State
    private let action: @MainActor () -> Void
    private var due: ContinuousClock.Instant?
    private var task: Task<Void, Never>?

    init(poll: Duration = .milliseconds(500), state: @escaping @MainActor () -> State,
         action: @escaping @MainActor () -> Void) {
        self.poll = poll
        self.state = state
        self.action = action
    }

    func request(after delay: Duration) {
        let next = ContinuousClock.now + delay
        due = due.map { max($0, next) } ?? next
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in await self?.run() }
    }

    func cancel() {
        task?.cancel()
        task = nil
        due = nil
    }

    func waitForCurrent() async { await task?.value }

    private func run() async {
        while !Task.isCancelled, let due {
            let remaining = ContinuousClock.now.duration(to: due)
            if remaining > .zero {
                try? await Task.sleep(for: remaining)
                continue
            }
            let current = state()
            if current == .wait {
                try? await Task.sleep(for: poll)
                continue
            }
            self.due = nil
            if current == .ready { action() }
        }
        // A cancelled run must not clear a task that replaced it.
        if !Task.isCancelled { task = nil }
    }
}

@MainActor
final class ResumeService {
    static let shared = ResumeService(runner: .live())
    static let enabledKey = "reopensLinkedApps"
    /// Passing through a workspace on the way to another one opens nothing.
    static let settle = Duration.milliseconds(600)

    private let runner: ResumeRunner
    private let defaults: UserDefaults
    private let delay: Duration
    private var visit: UUID?
    private var task: Task<Void, Never>?
    private var reported: Set<String> = []
    /// True until the current run has opened its apps and finished linking them.
    var isBusy: Bool { task != nil || chosen > 0 }
    /// Apps being opened because the user chose them.
    private var chosen = 0

    init(runner: ResumeRunner, defaults: UserDefaults = .standard, delay: Duration = settle) {
        self.runner = runner
        self.defaults = defaults
        self.delay = delay
    }

    /// On unless explicitly turned off.
    var enabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
    func setEnabled(_ value: Bool) {
        defaults.set(value, forKey: Self.enabledKey)
        if !value { cancel() }
    }

    /// The windows of these apps are linked here and nowhere else meanwhile.
    func isOpening(_ bundleID: String?) -> Bool { bundleID.map(runner.isPending) ?? false }

    /// Each visit gets one attempt. A new visit cancels work left from the previous one.
    func claim(_ current: UUID) -> Bool {
        guard visit != current else { return false }
        visit = current
        cancel()
        return true
    }

    /// Opens one app that the user asked for by name. Independent of the visit's own run and of the setting.
    func open(_ app: LinkApp, stillCurrent: @escaping @MainActor () -> Bool,
              wanted: @escaping @MainActor (LinkApp) -> Bool, prepare: @escaping ResumeRunner.Prepare,
              link: @escaping ResumeRunner.Link,
              finished: @escaping @MainActor (ResumeRunner.Result) -> Void) {
        chosen += 1
        Task { @MainActor [runner] in
            defer { chosen -= 1 }
            let result = await runner.run([app], stillCurrent: stillCurrent, wanted: wanted, prepare: prepare,
                                          link: link)
            if stillCurrent() { finished(result) }
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
    }

    func start(_ apps: [LinkApp], stillCurrent: @escaping @MainActor () -> Bool,
               wanted: @escaping @MainActor (LinkApp) -> Bool = { _ in true },
               prepare: @escaping ResumeRunner.Prepare = { _ in nil }, link: @escaping ResumeRunner.Link,
               finished: @escaping @MainActor (ResumeRunner.Result) -> Void) {
        guard !apps.isEmpty else { return }
        task = Task { @MainActor [weak self, runner, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            var result = await runner.run(apps, stillCurrent: stillCurrent, wanted: wanted, prepare: prepare,
                                          link: link)
            // A cancelled run may already have been replaced.
            guard !Task.isCancelled, let self else { return }
            self.task = nil
            guard stillCurrent() else { return }
            // An app that was moved or replaced would otherwise be reported at every visit.
            result.failed = result.failed.filter { self.reported.insert($0.lowercased()).inserted }
            result.notes = result.notes.filter { self.reported.insert($0).inserted }
            finished(result)
        }
    }

    func waitForCurrent() async { await task?.value }
}

extension AppDelegate {
    func addReopenToggle(to menu: NSMenu, service: ResumeService = .shared) {
        let enabled = service.enabled
        let toggle = add("Öppna kopplade appar vid byte", to: menu) { owner in
            service.setEnabled(!enabled)
            owner.inform(enabled ? "Stängda appar öppnas inte vid byte."
                : "Stängda appar öppnas när du byter till en arbetsyta där de är kopplade.")
        }
        toggle.state = enabled ? NSControl.StateValue.on : .off
        toggle.toolTip = "Gäller appar med en sparad koppling, inte när Reprise startar. En app som du inte vill få "
            + "öppnad tar du bort från arbetsytan under Sparade fönsterkopplingar."
    }

    /// Call after a completed workspace change that the user started. A launch has no previous workspace, so it
    /// does nothing. The switch is the request to open the apps linked to that workspace.
    func resumeAppsIfNeeded(service: ResumeService = .shared, saved: RestoreService = .shared) {
        guard let desktop, desktop.previousProject != nil, service.claim(desktop.visit), service.enabled else { return }
        // An unreadable list opens nothing. The restore that follows the switch reports it.
        guard let rules = try? saved.store.load() else { return }
        let request = openingRequest(service: service, saved: saved)
        service.start(rules.filter { $0.workspaces.contains(request.project) }.map(\.app),
                      stillCurrent: request.current, wanted: request.wanted, prepare: request.prepare,
                      link: request.link, finished: request.finished)
    }

    /// Opens one linked app of the active workspace. The user chose it, so the setting for switches does not matter.
    func openLinkedApp(_ bundleID: String, service: ResumeService, saved: RestoreService = .shared) {
        let request = openingRequest(service: service, saved: saved)
        guard let rule = (try? saved.store.load())?.first(where: {
            $0.app.bundleID.lowercased() == bundleID.lowercased() && $0.workspaces.contains(request.project)
        }) else {
            inform("Appens sparade koppling kunde inte läsas. Inget öppnades.")
            return
        }
        service.open(rule.app, stillCurrent: request.current, wanted: request.wanted, prepare: request.prepare,
                     link: request.link, finished: request.finished)
    }

    private struct OpeningRequest {
        let project: UUID
        let current: @MainActor () -> Bool
        let wanted: @MainActor (LinkApp) -> Bool
        let prepare: ResumeRunner.Prepare
        let link: ResumeRunner.Link
        let finished: @MainActor (ResumeRunner.Result) -> Void
    }

    /// Bound to the workspace and visit that are active now.
    private func openingRequest(service: ResumeService, saved: RestoreService) -> OpeningRequest {
        let visit = desktop.visit
        let project = desktop.active.id
        // Kept when the user turns to another app, so the saved link is read again at each step.
        let wanted: @MainActor (LinkApp) -> Bool = { [weak desktop] app in
            guard let desktop, !desktop.wasRemoved(app.bundleID, from: project) else { return false }
            return (try? saved.store.load())?.contains { $0.app == app && $0.workspaces.contains(project) } == true
        }
        desktop.isArriving = { [weak service] in service?.isOpening($0) == true }
        return OpeningRequest(project: project, current: { [weak desktop] in
            desktop?.visit == visit && desktop?.active.id == project
        }, wanted: wanted, prepare: { [weak self] in try self?.browserLaunch($0, in: project) }, link: { [weak self] app, process in
            guard let self else { return false }
            self.automaticLinks.reopened.opened(process.processIdentifier)
            self.minimizedLinks.pause()
            let linked = await self.linkReopened(app, process: process, home: project, saved: saved) { wanted(app) }
            self.automaticLinks.reopened.finished(process.processIdentifier, linked: linked)
            self.minimizedLinks.pause()
            // The app has no usable window yet, or the user has linked it. A saved link still applies later.
            if !linked { self.requestRestore(after: .milliseconds(1500)) }
            return linked
        }, finished: { [weak self] result in
            guard let self else { return }
            if let text = Self.resumeSummary(result, automatic: self.desktop.linksAutomatically) { self.inform(text) }
        })
    }

    static func resumeSummary(_ result: ResumeRunner.Result, automatic: Bool) -> String? {
        var parts: [String] = []
        if !result.linked.isEmpty { parts.append("Öppnade \(Desktop.listed(result.linked)).") }
        let manual = result.opened.filter { !result.linked.contains($0) }
        if !manual.isEmpty {
            parts.append("Öppnade \(Desktop.listed(manual)), men inget fönster kopplades. "
                + (automatic ? "Ta fram fönstret, så kopplas det." : "Använd Koppla eller lossa fönster."))
        }
        if !result.failed.isEmpty {
            parts.append("Kunde inte öppna eller bekräfta \(Desktop.listed(result.failed)).")
        }
        parts += result.notes
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    static let profileNotChosen = "Edge öppnades utan vald profil. Du kan välja en för varje arbetsyta under Befintlig Edge-profil."

    /// The workspace's chosen profile, or Edge's own choice if there is none. A chosen profile that cannot be
    /// confirmed opens nothing, since another profile could then get the workspace's windows.
    private func browserLaunch(_ app: LinkApp, in workspace: UUID) throws -> ResumeRunner.Launch? {
        guard LinkPolicy.isBrowser(app.bundleID) else { return nil }
        return try Self.browserLaunch(in: workspace, controller: profileController)
    }

    static func browserLaunch(in workspace: UUID, controller: ProfileController) throws -> ResumeRunner.Launch {
        let book: ProfileBook
        do { book = try controller.load() }
        catch { throw ResumeRunner.Refusal(text: "Profilkopplingarna kunde inte läsas. Edge öppnades inte.") }
        guard let profile = book.profile(for: workspace) else { return .init(arguments: [], note: profileNotChosen) }
        // The first access makes macOS ask, which must never happen as a side effect of a switch.
        guard !controller.access.needsExplanation else { throw ResumeRunner.Refusal(text: edgeFolderUnasked) }
        do {
            try ProfileLauncher.requirePolicy()
            try controller.check(profile.directory)
            controller.access.record(nil)
        } catch {
            controller.access.record(error)
            throw ResumeRunner.Refusal(text: error.localizedDescription)
        }
        return .init(arguments: ProfileLauncher.arguments(for: profile.directory))
    }

    /// True if the switch opens Edge because it is linked here. The older profile choices must not open it as well.
    func opensLinkedBrowser(in workspace: UUID, service: ResumeService = .shared, saved: RestoreService = .shared,
                            running: @MainActor (String) -> Bool = { !LinkedCopies.running($0).isEmpty }) -> Bool {
        guard service.enabled, !running(LinkPolicy.browser),
              !desktop.wasRemoved(LinkPolicy.browser, from: workspace) else { return false }
        return (try? saved.store.load())?.contains {
            LinkPolicy.isBrowser($0.app.bundleID) && $0.workspaces.contains(workspace)
        } == true
    }

    /// Links the windows of an app that this request started to the workspace it was started for. There the main
    /// window moves to its saved zone. In any other workspace the windows are hidden. Never raises, activates or
    /// reveals anything, so the user can keep working elsewhere.
    private func linkReopened(_ app: LinkApp, process: NSRunningApplication, home: UUID, saved: RestoreService,
                              wanted: @escaping @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + ResumeBinding.launchLimit
        let valid: @MainActor () -> Bool = {
            guard ContinuousClock.now < deadline, ManagedWindow.trusted, !process.isTerminated, wanted() else { return false }
            let copies = LinkedCopies.running(app.bundleID)
            return copies.count == 1 && copies[0].isEqual(process)
        }
        let look: @MainActor () -> SoleWindow<[ManagedWindow]> = {
            // A dialog or a pressed button means that the user is in the middle of something. Wait for it.
            guard !self.opening, !self.modal, NSEvent.pressedMouseButtons == 0 else { return .waiting }
            let windows = ManagedWindow.launchedWindows(in: process)
            return windows.isEmpty ? .waiting : .ready(windows)
        }
        guard let settled = await ResumeBinding.settle(
            attempts: .max, valid: valid, look: look, same: ResumeBinding.sameWindows,
            pause: { try await Task.sleep(for: ResumeBinding.interval) }
        ), let rule = try? saved.store.load().first(where: { $0.app == app }) else { return false }
        // No suspension until the windows are linked. The last look also tells which window is the main one now.
        guard case .ready(let windows) = look(), ResumeBinding.sameWindows(windows, settled) else { return false }
        let known = Set(desktop.book.projects.map(\.id))
        let removed = known.filter { desktop.wasRemoved(app.bundleID, from: $0) }
        let inFront = process.isActive
        guard let plan = desktop.compatible(RestoreRules.plan(rule, known: known).removing(removed),
                                            for: app.bundleID, home: home),
              let main = try? desktop.linkReopened(windows, plan: plan, home: home, verify: {
                try self.desktop.confirmCatalogue()
                guard valid(), NSEvent.pressedMouseButtons == 0 else { throw Desktop.Problem.changed }
            }) else { return false }
        guard desktop.isHere(main) else {
            // Hiding the app returns focus to another one, which is not a choice either.
            if inFront {
                quietFocus()
                noteStandingWindow()
            }
            return true
        }
        bringForwardIfAwaited(main, of: app.bundleID)
        await placeReopened(main) { valid() && self.desktop.isHere(main) }
        return true
    }

    /// Some apps apply their own saved frame shortly after the window appears. Place it once more in that case,
    /// but never after a click, since the user may have moved it.
    private func placeReopened(_ window: ManagedWindow, valid: @MainActor () -> Bool) async {
        for _ in 0..<ResumeBinding.required {
            let input = PlacementInput.capture()
            let placed = desktop.placeReopened(window, input: input)
            do { try await Task.sleep(for: ResumeBinding.interval * 2) } catch { return }
            guard valid(), !(placed && !input.unchanged) else { return }
        }
    }
}
