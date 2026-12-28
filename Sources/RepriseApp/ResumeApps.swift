import AppKit
import RepriseCore
import RepriseMac

/// Waits for one unambiguous window. Every wait is bounded and nothing is written here.
@MainActor
enum ResumeBinding {
    static let attempts = 25
    static let interval = Duration.milliseconds(400)
    static let limit = Duration.seconds(12)
    /// Consecutive looks at the same window, since an app may restore a second one shortly after.
    static let required = 3

    /// A launch date outside the request proves nothing about who started the process.
    nonisolated static func isNew(launched: Date?, requested: Date, now: Date) -> Bool {
        guard let launched else { return false }
        return launched >= requested && launched <= now
    }

    static func settle<Handle>(
        valid: @MainActor () -> Bool, look: @MainActor () -> SoleWindow<Handle>,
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

/// Opens approved apps one at a time. It never moves or raises a window. Linking is left to the
/// caller and only offered for a process that this request provably started.
@MainActor
final class ResumeRunner {
    struct Result: Equatable {
        var opened: [String] = []
        var linked: [String] = []
        var failed: [String] = []
    }

    /// Returns true only after the new process's window has been linked.
    typealias Link = @MainActor (NSRunningApplication) async -> Bool

    private let running: @MainActor (String) -> Bool
    private let verify: @MainActor (ResumeApp) async throws -> ResumeTarget
    private let open: @MainActor (ResumeApp, ResumeTarget) async throws -> NSRunningApplication?
    // An open request can outlive the workspace visit that started it.
    private var pending: Set<String> = []

    /// `open` returns the verified process only if it is provably new, otherwise nil.
    init(running: @escaping @MainActor (String) -> Bool,
         verify: @escaping @MainActor (ResumeApp) async throws -> ResumeTarget,
         open: @escaping @MainActor (ResumeApp, ResumeTarget) async throws -> NSRunningApplication?) {
        self.running = running
        self.verify = verify
        self.open = open
    }

    /// `prepare` runs immediately before each request, so it can record the state to compare with.
    /// `approved` is asked again before opening and linking, since an unlink withdraws the approval.
    func run(_ apps: [ResumeApp], stillCurrent: @MainActor () -> Bool,
             approved: @MainActor (ResumeApp) -> Bool = { _ in true },
             prepare: @MainActor () -> Link? = { nil }) async -> Result {
        var result = Result()
        for app in apps {
            guard !Task.isCancelled, stillCurrent() else { break }
            let key = app.bundleID.lowercased()
            guard !running(app.bundleID), approved(app), pending.insert(key).inserted else { continue }
            defer { pending.remove(key) }
            do {
                let target = try await verify(app)
                // Verification can take seconds. Check scope and duplicates again before the request.
                guard !Task.isCancelled, stillCurrent() else { break }
                guard !running(app.bundleID), approved(app) else { continue }
                let link = prepare()
                let process = try await open(app, target)
                result.opened.append(target.name)
                guard let link, let process, !Task.isCancelled, stillCurrent(), approved(app) else { continue }
                if await link(process) { result.linked.append(target.name) }
            } catch {
                result.failed.append(app.bundleID)
            }
        }
        return result
    }

    static func live() -> ResumeRunner {
        ResumeRunner(running: { id in
            !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
        }, verify: { app in
            let found = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: app.bundleID)
                .filter(ResumePolicy.isStandardLocation)
            guard Set(found.map(\.path)).count == 1, let url = found.first else { throw ResumeFailure.location }
            return try await Task.detached(priority: .userInitiated) {
                try ResumeSignature.verify(app, at: url)
            }.value
        }, open: { app, target in
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.addsToRecentItems = false
            config.promptsUserIfNeeded = false
            // Prefer any copy that started meanwhile to a second instance. It is verified below.
            config.createsNewApplicationInstance = false
            config.allowsRunningApplicationSubstitution = true
            guard try ResumeSignature.stamp(target.url, executable: target.executable) == target.stamp
            else { throw ResumeFailure.identity }
            let absent = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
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
    static let shared = ResumeService(
        store: ResumeStore(directory: URL.applicationSupportDirectory
            .appendingPathComponent("Reprise", isDirectory: true)),
        runner: .live()
    )

    let store: ResumeStore
    private let runner: ResumeRunner
    private var visit: UUID?
    private var task: Task<Void, Never>?
    /// True until the current run has opened its apps and finished linking them.
    var isBusy: Bool { task != nil }

    init(store: ResumeStore, runner: ResumeRunner) {
        self.store = store
        self.runner = runner
    }

    /// Each visit gets one attempt. A new visit cancels work left from the previous one.
    func claim(_ current: UUID) -> Bool {
        guard visit != current else { return false }
        visit = current
        task?.cancel()
        task = nil
        return true
    }

    func start(_ apps: [ResumeApp], stillCurrent: @escaping @MainActor () -> Bool,
               approved: @escaping @MainActor (ResumeApp) -> Bool = { _ in true },
               prepare: @escaping @MainActor () -> ResumeRunner.Link?,
               finished: @escaping @MainActor (ResumeRunner.Result) -> Void) {
        guard !apps.isEmpty else { return }
        task = Task { @MainActor [weak self, runner] in
            let result = await runner.run(apps, stillCurrent: stillCurrent, approved: approved, prepare: prepare)
            // A cancelled run may already have been replaced.
            guard !Task.isCancelled else { return }
            self?.task = nil
            if stillCurrent() { finished(result) }
        }
    }

    func waitForCurrent() async { await task?.value }
}

extension Desktop {
    /// Links without raising, activating or revealing anything. bindProjectWindow would take focus
    /// seconds after the switch, possibly while the user types elsewhere. The shared recovery commit
    /// has no Edge-specific effect. It refuses an app that already has any linked window.
    func linkResumed(_ window: Window, project: UUID) throws {
        try recoverBrowser(window, project: project)
    }
}

extension AppDelegate {
    private static var resumeLimits: String {
        """
        Appen öppnas bara när du byter till arbetsytan, inte när Reprise startar. Den hoppas över om den redan är igång. \
        Om du har avslutat appen öppnas den alltså igen vid nästa byte hit.

        Reprise öppnar appen utan dokument eller andra instruktioner. Om Reprise startade appen och den visar exakt ett \
        vanligt fönster kopplas fönstret automatiskt till arbetsytan. Det flyttas inte. Om något är oklart eller ändras \
        under tiden kopplas inget, och du kan koppla fönstret själv. \
        Appen kan själv återställa fönster, ansluta till nätet eller ta fokus.

        Bara signerade appar direkt i mappen Program kan väljas. Edge, Apples appar och bakgrundsappar ingår inte. \
        Appens signatur kontrolleras före varje öppning.
        """
    }

    /// Settings for the active workspace. Browsing the menu never verifies or opens an app.
    func addResumeMenu(to menu: NSMenu, front: ManagedWindow?, service: ResumeService = .shared) {
        let project = desktop.active
        let section = submenu("Arbetsytans appar", in: menu)
        let saved: [ResumeApp]
        do { saved = try service.store.load().filter { $0.workspace == project.id } }
        catch {
            add("Applistan kunde inte läsas säkert", to: section) { _ in }.isEnabled = false
            return
        }
        let ready = !opening && !modal
        add(saved.isEmpty ? "Inga appar öppnas igen" : "Öppnas vid byte till \(project.name)", to: section) { _ in }
            .isEnabled = false
        for app in saved {
            add("Glöm \(app.bundleID)…", to: section) { owner in
                guard owner.prompt("Sluta öppna appen igen?",
                                   message: "\(app.bundleID) öppnas inte längre vid byte till \(project.name). Appen och dess fönster lämnas orörda.",
                                   button: "Glöm", cancel: true, destructive: true) != nil else { return }
                try service.store.update { $0.removeAll { $0.workspace == app.workspace && $0.bundleID == app.bundleID } }
                owner.inform("Appen öppnas inte längre automatiskt.")
            }.isEnabled = ready
        }
        section.addItem(.separator())

        if let front, let app = resumeCandidate(front), let id = app.bundleIdentifier {
            let known = saved.contains { $0.bundleID == id }
            add(known ? "\(front.appName) är redan vald" : "Öppna \(front.appName) igen vid byte…", to: section) {
                try $0.approveResume(front, service: service)
            }.isEnabled = ready && !known && saved.count < ResumeStore.maximumPerWorkspace
        } else {
            let row = add("Välj en kopplad app för att lägga till den", to: section) { _ in }
            row.isEnabled = false
            row.toolTip = "Koppla först appens fönster till arbetsytan. Appen måste ligga direkt i mappen Program."
        }
        add("Så fungerar det…", to: section) { owner in
            _ = owner.prompt("Öppna appar igen", message: Self.resumeLimits, button: "OK")
        }.isEnabled = ready
    }

    /// Call after a completed workspace change. A launch has no previous workspace, so it does nothing.
    func resumeAppsIfNeeded(service: ResumeService = .shared) {
        guard let desktop, desktop.previousProject != nil, service.claim(desktop.visit) else { return }
        let visit = desktop.visit
        let project = desktop.active.id
        let apps: [ResumeApp]
        do { apps = try service.store.load().filter { $0.workspace == project } }
        catch {
            inform("Applistan kunde inte läsas säkert. Inga appar öppnades.")
            return
        }
        service.start(apps, stillCurrent: { [weak self] in
            self?.desktop.visit == visit && self?.desktop.active.id == project
        }, approved: { [store = service.store] app in
            store.stillApproves(app)
        }, prepare: { [weak self] in
            self?.prepareResumeLink()
        }, finished: { [weak self] result in
            if let text = Self.resumeSummary(result) { self?.inform(text) }
        })
    }

    static func resumeSummary(_ result: ResumeRunner.Result) -> String? {
        var parts: [String] = []
        if !result.linked.isEmpty {
            parts.append("Öppnade och kopplade \(result.linked.joined(separator: ", ")).")
        }
        let manual = result.opened.filter { !result.linked.contains($0) }
        if !manual.isEmpty {
            parts.append("Öppnade \(manual.joined(separator: ", ")). Koppla fönstren själv.")
        }
        if !result.failed.isEmpty {
            parts.append("Kunde inte öppna eller bekräfta \(result.failed.joined(separator: ", ")).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Any difference means that the user, a display or another instance changed something meanwhile.
    private struct ResumeContext: Equatable {
        let visit: UUID, project: UUID, revision: Int64
        let manual: UInt64, display: UInt64, drag: UInt64
    }

    /// Nil while Reprise is busy or lacks access. Nothing is linked in that case.
    private func resumeContext() -> ResumeContext? {
        guard let desktop, ManagedWindow.trusted, !opening, !modal else { return nil }
        return ResumeContext(visit: desktop.visit, project: desktop.active.id, revision: desktop.revision,
                             manual: desktop.manualGeneration, display: displayGeneration,
                             drag: drag.dragGeneration)
    }

    private func prepareResumeLink() -> ResumeRunner.Link? {
        guard let context = resumeContext() else { return nil }
        return { [weak self] process in
            guard let self, let id = process.bundleIdentifier, ResumePolicy.allows(id) else { return false }
            let deadline = ContinuousClock.now + ResumeBinding.limit
            let valid: @MainActor () -> Bool = {
                guard ContinuousClock.now < deadline, !process.isTerminated else { return false }
                let copies = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                return copies.count == 1 && copies[0].isEqual(process) && self.resumeContext() == context
            }
            guard let window = await ResumeBinding.settle(
                valid: valid, look: { ManagedWindow.soleWindow(in: process) },
                same: { $0.same(as: $1) }, pause: { try await Task.sleep(for: ResumeBinding.interval) }
            ) else { return false }
            // No suspension from here on. A pressed button may be an unfinished move.
            guard !Task.isCancelled, NSEvent.pressedMouseButtons & 1 == 0,
                  (try? self.desktop.confirmCatalogue()) != nil,
                  case .ready(let current) = ManagedWindow.soleWindow(in: process),
                  current.same(as: window), valid() else { return false }
            return (try? self.desktop.linkResumed(window, project: context.project)) != nil
        }
    }

    /// The exact process behind a window that is already linked to the active workspace.
    private func resumeCandidate(_ window: ManagedWindow) -> NSRunningApplication? {
        guard desktop.pinCandidate(for: window) != nil,
              let app = NSWorkspace.shared.runningApplications.first(where: { window.belongs(to: $0) }),
              !app.isTerminated, app.activationPolicy == .regular,
              let id = app.bundleIdentifier, ResumePolicy.allows(id),
              let url = app.bundleURL, ResumePolicy.isStandardLocation(url) else { return nil }
        return app
    }

    private func approveResume(_ window: ManagedWindow, service: ResumeService) throws {
        let visit = desktop.visit
        let revision = desktop.revision
        let project = desktop.active
        guard let app = resumeCandidate(window), let id = app.bundleIdentifier, let url = app.bundleURL
        else { throw Desktop.Problem.changed }
        let pid = app.processIdentifier
        // This consent covers both opening the app and linking its sole new window.
        guard prompt("Öppna och koppla \(window.appName) vid byte till \(project.name)?",
                     message: Self.resumeLimits + "\n\nReprise sparar bara arbetsytans ID, \(id) och appens signaturidentitet på den här datorn.",
                     button: "Tillåt", cancel: true) != nil else { return }
        inform("Kontrollerar appens signatur…")
        let workspace = project.id
        Task { @MainActor [weak self] in
            let result: Swift.Result<ResumeApp, any Error>
            do {
                result = .success(try await Task.detached(priority: .userInitiated) {
                    try ResumeSignature.capture(bundleID: id, at: url, pid: pid) {
                        ResumeApp(workspace: workspace, bundleID: id, team: $0, requirement: $1)
                    }
                }.value)
            } catch { result = .failure(error) }
            guard let self else { return }
            self.perform {
                let approved = try result.get()
                // The approval covers this workspace and this still linked process only.
                guard self.desktop.visit == visit, self.desktop.revision == revision,
                      self.resumeCandidate(window)?.processIdentifier == pid else { throw Desktop.Problem.changed }
                try self.desktop.confirmCatalogue()
                let current = Set(self.desktop.book.projects.map(\.id))
                try service.store.update { apps in
                    // Drop approvals for removed workspaces, and replace an older identity.
                    apps.removeAll {
                        !current.contains($0.workspace) || ($0.workspace == project.id && $0.bundleID == id)
                    }
                    apps.append(approved)
                }
                self.inform("\(window.appName) öppnas igen vid byte till \(project.name).")
            }
        }
    }
}
