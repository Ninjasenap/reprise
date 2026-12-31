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

    /// A start outside the request proves nothing about who started the process. `launched` is the kernel's time,
    /// which is when the process came to be, some milliseconds before LaunchServices dates its launch.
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
        var failed: [AppKey] = []

        /// Two installed copies can have the same display name. Each linked name accounts for just one launch.
        var unlinked: [String] {
            var remaining = linked
            return opened.filter { name in
                guard let index = remaining.firstIndex(of: name) else { return true }
                remaining.remove(at: index)
                return false
            }
        }
    }

    /// Returns true only after the new process's windows have been linked.
    typealias Link = @MainActor (LinkApp, NSRunningApplication) async -> Bool

    private let running: @MainActor (LinkApp) -> Bool
    private let verify: @MainActor (LinkApp) async throws -> ResumeTarget
    private let open: @MainActor (LinkApp, ResumeTarget) async throws -> NSRunningApplication?
    // An open request can outlive the workspace visit that started it.
    private var pending: Set<AppKey> = []

    /// `open` returns the verified process only if it is provably new, otherwise nil.
    init(running: @escaping @MainActor (LinkApp) -> Bool,
         verify: @escaping @MainActor (LinkApp) async throws -> ResumeTarget,
         open: @escaping @MainActor (LinkApp, ResumeTarget) async throws -> NSRunningApplication?) {
        self.running = running
        self.verify = verify
        self.open = open
    }

    /// True until the app has been opened and its windows linked, or that has been given up.
    func isPending(_ key: AppKey) -> Bool { pending.contains(key) }

    /// `wanted` is asked again before opening and linking, since the user may unlink the app meanwhile.
    func run(_ apps: [LinkApp], stillCurrent: @escaping @MainActor () -> Bool,
             wanted: @escaping @MainActor (LinkApp) -> Bool = { _ in true },
             link: @escaping Link) async -> Result {
        var result = Result()
        var links: [(name: String, task: Task<Bool, Never>)] = []
        for app in apps {
            guard !Task.isCancelled, stillCurrent() else { break }
            let key = app.appKey
            guard LinkPolicy.opens(app.bundleID), !running(app), wanted(app), pending.insert(key).inserted
            else { continue }
            var linking = false
            defer { if !linking { pending.remove(key) } }
            do {
                let target = try await verify(app)
                // Verification can take seconds. Check scope and duplicates again before the request.
                guard !Task.isCancelled, stillCurrent() else { break }
                guard !running(app), wanted(app) else { continue }
                let process = try await open(app, target)
                result.opened.append(target.name)
                guard let process, wanted(app) else { continue }
                linking = true
                links.append((target.name, Task { @MainActor in
                    defer { self.pending.remove(key) }
                    return await link(app, process)
                }))
            } catch {
                // A check that ran out of time says nothing about the app. Nothing is opened or linked from here,
                // and the next visit checks again.
                if ResumeFailure.settles(error) { result.failed.append(key) }
            }
        }
        for (name, task) in links {
            if await task.value { result.linked.append(name) }
        }
        return result
    }

    /// A legacy link is ambiguous if any other application folder contains a copy.
    static func location(of bundleID: String) -> URL? {
        location(among: NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID))
    }

    static func location(among all: [URL], home: String = LinkPolicy.home) -> URL? {
        let found = all.filter { LinkPolicy.isStandardLocation($0, home: home) }
        // Safari may be registered both at its public link and at its real location.
        let paths = found.map { LinkPolicy.resolved($0, home: home)?.path ?? $0.path }
        return Set(paths).count == 1 ? found.first : nil
    }

    static func soleKey(for bundleID: String) -> AppKey? {
        guard let url = location(of: bundleID), let location = LinkPolicy.canonicalLocation(of: url) else { return nil }
        return AppKey(bundleID: bundleID, location: location)
    }

    /// Only legacy links use the installed copy lookup. A missing or replaced bundle never selects a sibling.
    static func location(for app: LinkApp, home: String = LinkPolicy.home,
                         sole: @MainActor (String) -> URL? = location(of:)) -> URL? {
        if app.isLegacy { return sole(app.bundleID) }
        guard let url = LinkPolicy.expandLocation(app.location, home: home),
              let resolved = LinkPolicy.resolved(url, home: home),
              Bundle(url: resolved)?.bundleIdentifier?.lowercased() == app.bundleID.lowercased() else { return nil }
        return resolved
    }

    static func live() -> ResumeRunner {
        ResumeRunner(running: { app in
            !LinkedCopies.running(for: app).isEmpty
        }, verify: { app in
            guard let url = location(for: app) else { throw ResumeFailure.location }
            return try await ResumeSignature.run(key: "open " + url.path) {
                try ResumeSignature.verify(app, at: url)
            }
        }, open: { app, target in
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.addsToRecentItems = false
            config.promptsUserIfNeeded = false
            // The installed set can change during the signature check.
            if app.isLegacy {
                guard let sole = location(of: app.bundleID), LinkPolicy.resolved(sole)?.path == target.url.path
                else { throw ResumeFailure.location }
            }
            // A running sibling must not receive the request for this copy.
            let newInstance = LinkedCopies.needsNewInstance(for: app)
            config.createsNewApplicationInstance = newInstance
            config.allowsRunningApplicationSubstitution = !newInstance
            guard try ResumeSignature.stamp(target.url, executable: target.executable) == target.stamp
            else { throw ResumeFailure.identity }
            let absent = LinkedCopies.running(for: app).isEmpty
            let requested = Date()
            let opened = try await NSWorkspace.shared.openApplication(at: target.url, configuration: config)
            let pid = opened.processIdentifier
            guard !opened.isTerminated, opened.bundleIdentifier == app.bundleID,
                  let openedURL = opened.bundleURL,
                  (LinkPolicy.resolved(openedURL)?.path ?? openedURL.path) == target.url.path
            else { throw ResumeFailure.launch }
            try await ResumeSignature.run {
                try ResumeSignature.verifyRunning(app, pid: pid, at: target.url)
            }
            guard absent, !opened.isTerminated, opened.processIdentifier == pid,
                  ResumeBinding.isNew(launched: ProcessStart.of(opened), requested: requested, now: Date())
            else { return nil }
            return opened
        })
    }
}

/// What to do about a linked app that is running without a linked window here.
enum MissingWindow {
    enum Step: Equatable { case ask, show, leave }
    /// Longer than an app needs to answer a click in the Dock.
    static let limit = Duration.seconds(6)

    /// `windows` is nil if the app did not answer. `chosen` means that the user asked for this app by name.
    static func step(windows: Int?, chosen: Bool) -> Step {
        guard let windows else { return .leave }
        if windows == 0 { return .ask }
        return chosen || windows == 1 ? .show : .leave
    }

    static func failure(_ app: String, here: String) -> String {
        "\(app) visade inget fönster, så inget kopplades till \(here). Öppna ett fönster i appen, så kopplas det."
    }
}

/// Merges requests to restore window links into one attempt after the latest requested delay.
///
/// While the state says wait, it is asked again after `poll`. `away` says that the wait is for the user: sleep, a
/// lock, another user's session or a display that is off. Nothing can change until the user is back, so the
/// schedule then rests for `absence` instead. A request ends that rest at once, and that is how the caller says
/// that the user may be back. The rest also ends by itself, in case nobody says so.
@MainActor
final class RestoreSchedule {
    enum State { case ready, wait, drop }

    private let poll: Duration
    private let absence: Duration
    private let away: @MainActor () -> Bool
    private let state: @MainActor () -> State
    private let action: @MainActor () -> Void
    private var due: ContinuousClock.Instant?
    private var task: Task<Void, Never>?
    private var rest: Task<Void, Never>?

    init(poll: Duration = .milliseconds(500), absence: Duration = .seconds(30),
         away: @escaping @MainActor () -> Bool = { false }, state: @escaping @MainActor () -> State,
         action: @escaping @MainActor () -> Void) {
        self.poll = poll
        self.absence = absence
        self.away = away
        self.state = state
        self.action = action
    }

    /// The user may be back. A long rest ends and the state is asked again. Asks for nothing by itself.
    func wake() { rest?.cancel() }

    func request(after delay: Duration) {
        let next = ContinuousClock.now + delay
        due = due.map { max($0, next) } ?? next
        // Something has happened, perhaps the user's return.
        wake()
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in await self?.run() }
    }

    func cancel() {
        task?.cancel()
        rest?.cancel()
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
                if away() { await restUntilRequested() } else { try? await Task.sleep(for: poll) }
                continue
            }
            self.due = nil
            if current == .ready { action() }
        }
        // A cancelled run must not clear a task that replaced it.
        if !Task.isCancelled { task = nil }
    }

    /// Ends after `absence`, at a request or when the schedule is cancelled.
    private func restUntilRequested() async {
        // Detached, so that the end of the rest does not wait for its own turn on the main actor first.
        let rest = Task.detached { [absence] in _ = try? await Task.sleep(for: absence) }
        self.rest = rest
        await rest.value
        if self.rest == rest { self.rest = nil }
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
    private var reported: Set<AppKey> = []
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
    func isOpening(_ key: AppKey?) -> Bool { key.map(runner.isPending) ?? false }

    func isOpening(_ app: NSRunningApplication) -> Bool {
        guard let key = AppKey.forProcess(app) else { return false }
        return LinkedCopies.matches(key, pid: app.processIdentifier, contains: runner.isPending)
    }

    /// Each visit gets one attempt. A new visit cancels work left from the previous one.
    func claim(_ current: UUID) -> Bool {
        guard visit != current else { return false }
        visit = current
        cancel()
        return true
    }

    /// Opens one app that the user asked for by name. Independent of the visit's own run and of the setting.
    func open(_ app: LinkApp, stillCurrent: @escaping @MainActor () -> Bool,
              wanted: @escaping @MainActor (LinkApp) -> Bool, link: @escaping ResumeRunner.Link,
              finished: @escaping @MainActor (ResumeRunner.Result) -> Void) {
        chosen += 1
        Task { @MainActor [runner] in
            defer { chosen -= 1 }
            let result = await runner.run([app], stillCurrent: stillCurrent, wanted: wanted, link: link)
            if stillCurrent() { finished(result) }
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
    }

    func start(_ apps: [LinkApp], stillCurrent: @escaping @MainActor () -> Bool,
               wanted: @escaping @MainActor (LinkApp) -> Bool = { _ in true },
               link: @escaping ResumeRunner.Link,
               finished: @escaping @MainActor (ResumeRunner.Result) -> Void) {
        guard !apps.isEmpty else { return }
        task = Task { @MainActor [weak self, runner, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            var result = await runner.run(apps, stillCurrent: stillCurrent, wanted: wanted, link: link)
            // A cancelled run may already have been replaced.
            guard !Task.isCancelled, let self else { return }
            self.task = nil
            guard stillCurrent() else { return }
            // An app that was moved or replaced would otherwise be reported at every visit.
            result.failed = result.failed.filter { self.reported.insert($0).inserted }
            finished(result)
        }
    }

    func waitForCurrent() async { await task?.value }
}

extension AppDelegate {
    /// Call after a completed workspace change that the user started. A launch has no previous workspace, so it
    /// does nothing. The switch is the request to open the apps linked to that workspace.
    func resumeAppsIfNeeded(service: ResumeService = .shared, saved: RestoreService = .shared) {
        guard let desktop, desktop.previousProject != nil, service.claim(desktop.visit), service.enabled else { return }
        // An unreadable list opens nothing. The restore that follows the switch reports it.
        guard let loaded = try? saved.store.load() else { return }
        let rules = RestoreRules.effective(loaded, soleKey: ResumeRunner.soleKey)
        let request = openingRequest(service: service, saved: saved)
        let here = rules.filter { $0.workspaces.contains(request.project) }.map(\.app)
        showMissingWindows(of: here, request: request, service: service)
        service.start(here,
                      stillCurrent: request.current, wanted: request.wanted, link: request.link, finished: request.finished)
    }

    /// Opens one linked app of the active workspace. The user chose it, so the setting for switches does not matter.
    func openLinkedApp(_ key: AppKey, service: ResumeService, saved: RestoreService = .shared) {
        let request = openingRequest(service: service, saved: saved)
        let rules = (try? saved.store.load()).map { RestoreRules.effective($0, soleKey: ResumeRunner.soleKey) } ?? []
        guard let rule = rules.first(where: { $0.key == key && $0.workspaces.contains(request.project) }) else {
            inform("Appens sparade koppling kunde inte läsas. Inget öppnades.", .failure)
            return
        }
        service.open(rule.app, stillCurrent: request.current, wanted: request.wanted, link: request.link, finished: request.finished)
    }

    /// A linked app that is running without a window here shows one after the switch. Several windows elsewhere are
    /// left alone, since only the user can say which one is meant.
    private func showMissingWindows(of apps: [LinkApp], request: OpeningRequest, service: ResumeService) {
        Task { @MainActor [weak self] in
            // As for closed apps, passing through a workspace shows nothing.
            try? await Task.sleep(for: ResumeService.settle)
            for app in apps {
                guard let self, request.current() else { return }
                guard request.wanted(app), !service.isOpening(app.appKey),
                      // A choice in Krans may have asked the app already.
                      let process = restoreProcess(for: app), !isArriving(process),
                      !desktop.hasWindow(of: process, in: request.project) else { continue }
                switch MissingWindow.step(windows: ManagedWindow.ordinaryWindows(in: process)?.count, chosen: false) {
                case .ask: await reopenWindow(of: app, process: process, in: request.project, wanted: request.wanted)
                case .show:
                    guard NSEvent.pressedMouseButtons == 0, !modal,
                          (try? await Self.verifyRestore(app, process: process)) != nil else {
                        if !request.current() { return }
                        continue
                    }
                    guard request.current() else { return }
                    guard request.wanted(app), !service.isOpening(app.appKey),
                          restoreProcess(for: app)?.isEqual(process) == true, !isArriving(process),
                          !desktop.hasWindow(of: process, in: request.project),
                          NSEvent.pressedMouseButtons == 0, !modal,
                          let current = ManagedWindow.ordinaryWindows(in: process),
                          case .show = MissingWindow.step(windows: current.count, chosen: false),
                          let window = current.first else { continue }
                    minimizedLinks.pause()
                    if (try? desktop.linkShown(window, focus: false)) != nil {
                        _ = desktop.placeReopened(window, input: .capture())
                    }
                    minimizedLinks.pause()
                case .leave: continue
                }
            }
        }
    }

    /// The user chose a linked app that is running without a linked window here. The choice is confirmed only when
    /// a window is in view.
    func showWindow(of key: AppKey, named name: String, service: ResumeService = .shared,
                    saved: RestoreService = .shared) {
        let request = openingRequest(service: service, saved: saved)
        let rules = (try? saved.store.load()).map { RestoreRules.effective($0, soleKey: ResumeRunner.soleKey) } ?? []
        guard let rule = rules.first(where: { $0.key == key && $0.workspaces.contains(request.project) }),
              let process = restoreProcess(for: rule.app) else {
            awaitedApp = nil
            inform(MissingWindow.failure(name, here: desktop.active.name), .failure)
            return
        }
        let windows = ManagedWindow.ordinaryWindows(in: process)
        switch MissingWindow.step(windows: windows?.count, chosen: true) {
        case .show:
            awaitedApp = nil
            Task { @MainActor [weak self] in
                guard let self else { return }
                let verified = (try? await Self.verifyRestore(rule.app, process: process)) != nil
                guard request.current() else { return }
                guard verified, request.wanted(rule.app),
                      restoreProcess(for: rule.app)?.isEqual(process) == true,
                      !desktop.hasWindow(of: process, in: request.project),
                      let current = ManagedWindow.ordinaryWindows(in: process),
                      case .show = MissingWindow.step(windows: current.count, chosen: true),
                      let window = current.first else {
                    inform(MissingWindow.failure(name, here: desktop.active.name), .failure)
                    return
                }
                quietFocus()
                do { inform(try desktop.linkShown(window, focus: true), near: window) }
                catch { inform(MissingWindow.failure(name, here: desktop.active.name), .failure) }
                quietFocus()
            }
        case .ask:
            Task { @MainActor [weak self] in
                guard let self else { return }
                let linked = await reopenWindow(of: rule.app, process: process, in: request.project, wanted: request.wanted)
                guard request.current() else { return }
                if !linked { awaitedApp = nil }
                inform(linked ? "\(name) är kopplat till \(desktop.active.name)."
                    : MissingWindow.failure(name, here: desktop.active.name), linked ? .done : .failure)
            }
        case .leave:
            awaitedApp = nil
            inform(MissingWindow.failure(name, here: desktop.active.name), .failure)
        }
    }

    /// The app is running without any window. Asks it for one, as a click in the Dock would, and links that.
    @discardableResult
    func reopenWindow(of app: LinkApp, process: NSRunningApplication, in project: UUID,
                      wanted: @escaping @MainActor (LinkApp) -> Bool) async -> Bool {
        let copies = LinkedCopies.running(for: app)
        guard copies.count == 1, copies[0].isEqual(process),
              (try? await Self.verifyRestore(app, process: process)) != nil, wanted(app),
              !app.isLegacy || restoreProcess(for: app)?.isEqual(process) == true,
              await Self.askForWindow(process) else { return false }
        let pid = process.processIdentifier
        automaticLinks.reopened.opened(pid)
        minimizedLinks.pause()
        let linked = await linkReopened(app, process: process, home: project, saved: .shared,
                                        limit: MissingWindow.limit) { wanted(app) }
        // An app that shows nothing now may still be brought forward by the user.
        automaticLinks.reopened.finished(pid, linked: true)
        minimizedLinks.pause()
        return linked
    }

    /// Asks a running app for a window without activating it. False if another process would have answered.
    static func askForWindow(_ process: NSRunningApplication) async -> Bool {
        guard LinkPolicy.opens(process.bundleIdentifier), let url = process.bundleURL else { return false }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = false
        options.addsToRecentItems = false
        options.promptsUserIfNeeded = false
        options.allowsRunningApplicationSubstitution = false
        return (try? await NSWorkspace.shared.openApplication(at: url, configuration: options))?.isEqual(process) == true
    }

    private struct OpeningRequest {
        let project: UUID
        let current: @MainActor () -> Bool
        let wanted: @MainActor (LinkApp) -> Bool
        let link: ResumeRunner.Link
        let finished: @MainActor (ResumeRunner.Result) -> Void
    }

    /// Bound to the workspace and visit that are active now.
    private func openingRequest(service: ResumeService, saved: RestoreService) -> OpeningRequest {
        let visit = desktop.visit
        let project = desktop.active.id
        // Kept when the user turns to another app, so the saved link is read again at each step.
        let wanted: @MainActor (LinkApp) -> Bool = { [weak desktop] app in
            guard let desktop, !desktop.wasRemoved(app.appKey, from: project) else { return false }
            return (try? saved.store.load())?.contains { $0.app == app && $0.workspaces.contains(project) } == true
        }
        desktop.isArriving = { [weak service] in service?.isOpening($0) == true }
        return OpeningRequest(project: project, current: { [weak desktop] in
            desktop?.visit == visit && desktop?.active.id == project
        }, wanted: wanted, link: { [weak self] app, process in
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
            if let text = Self.resumeSummary(result, automatic: self.desktop.linksAutomatically) {
                self.inform(text, Self.resumeKind(result))
            }
        })
    }

    /// A check when every app that was opened got its window linked. A warning when one is left to the user.
    static func resumeKind(_ result: ResumeRunner.Result) -> StatusNotice.Kind {
        result.failed.isEmpty && result.unlinked.isEmpty ? .done : .warning
    }

    static func resumeSummary(_ result: ResumeRunner.Result, automatic: Bool) -> String? {
        var parts: [String] = []
        if !result.linked.isEmpty { parts.append("Öppnade \(Desktop.listed(result.linked)).") }
        let manual = result.unlinked
        if !manual.isEmpty {
            parts.append("Öppnade \(Desktop.listed(manual)), men inget fönster kopplades. "
                + (automatic ? "Ta fram fönstret, så kopplas det." : "Använd Koppla eller lossa fönster."))
        }
        if !result.failed.isEmpty {
            parts.append("Kunde inte öppna eller bekräfta \(Desktop.listed(result.failed.map(\.bundleID))).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Links the windows of an app that this request started to the workspace it was started for. There the main
    /// window moves to its saved zone. In any other workspace the windows are hidden. Never raises, activates or
    /// reveals anything, so the user can keep working elsewhere.
    private func linkReopened(_ app: LinkApp, process: NSRunningApplication, home: UUID, saved: RestoreService,
                              limit: Duration = ResumeBinding.launchLimit, wanted: @escaping @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + limit
        let valid: @MainActor () -> Bool = {
            guard ContinuousClock.now < deadline, ManagedWindow.trusted, !process.isTerminated, wanted() else { return false }
            if app.isLegacy { return self.restoreProcess(for: app)?.isEqual(process) == true }
            let copies = LinkedCopies.running(for: app)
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
        let removed = known.filter { desktop.wasRemoved(app.appKey, from: $0) }
        let inFront = process.isActive
        let plan = RestoreRules.plan(rule, known: known).removing(removed)
        guard let main = try? desktop.linkReopened(windows, plan: plan, home: home, verify: {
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
        bringForwardIfAwaited(main, of: app.appKey)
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
