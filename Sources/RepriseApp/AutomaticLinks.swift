import AppKit
import RepriseCore
import RepriseMac

/// Decides whether a focus change comes from the user. Lives in memory only and keeps no history.
struct AutomaticLinkGate {
    /// Input this long ago can still have caused the change. A new app may need time to open its window.
    static let recent = 10.0, launching = 30.0
    /// macOS counts a press up to 430 ms late, and hiding or showing windows moves focus a moment afterwards.
    static let settling = Duration.milliseconds(500)

    /// Input when Reprise last did something. A later focus change without new input comes from Reprise.
    private var baseline: UInt32?
    /// Changes before this time follow from what Reprise did, whatever has been typed or clicked since.
    private var settled: ContinuousClock.Instant?

    /// Call after everything Reprise does that can move focus.
    mutating func mark(_ input: InputCount, now: ContinuousClock.Instant = .now) {
        baseline = input.presses
        settled = now + Self.settling
    }

    /// The press behind the latest mark has been counted by now.
    mutating func settle(_ input: InputCount) { baseline = input.presses }

    func isSettling(now: ContinuousClock.Instant = .now) -> Bool { settled.map { now < $0 } ?? false }

    /// `event` is when the window came forward. The press behind it may not have been counted yet, so the answer
    /// can be to ask again. `broughtBack` is a window that was out of view, which macOS never does by itself.
    func verdict(event: ContinuousClock.Instant, launching: Bool, broughtBack: Bool = false, input: InputCount,
                 now: ContinuousClock.Instant = .now) -> LinkVerdict {
        if !broughtBack, let settled, event < settled { return .refuse(.settling) }
        guard input.presses != baseline else {
            return now < event + Self.settling ? .wait : .refuse(.noInput)
        }
        return input.secondsSince <= (launching ? Self.launching : Self.recent) ? .accept : .refuse(.oldInput)
    }
}

/// The window in front when a workspace became active, or behind Reprise's own dial or dialog. Staying there is not a
/// choice, so typing or clicking in it links nothing. It counts again once the user has been in another window or has
/// put it away.
struct StandingWindow<Window> {
    private var window: Window?
    private var pid: pid_t?

    mutating func set(_ window: Window?, pid: pid_t?) {
        self.window = window
        self.pid = pid
    }

    mutating func activated(_ other: pid_t) { if other != pid { set(nil, pid: nil) } }

    /// True if `other` has come forward since. Then the first window is no longer special.
    mutating func isPassed(by other: Window, same: (Window, Window) -> Bool) -> Bool {
        guard let window else { return true }
        guard !same(window, other) else { return false }
        set(nil, pid: nil)
        return true
    }
}

/// Apps that Reprise has opened. One that comes forward by itself is not the user's choice, whatever has been
/// typed or clicked meanwhile. It counts again once the user has been in another app.
struct ReopenedApps {
    /// An app may activate itself a moment after its first window.
    static let grace = Duration.seconds(10)
    private var entries: [pid_t: (until: ContinuousClock.Instant?, front: Bool)] = [:]

    mutating func opened(_ pid: pid_t) { entries[pid] = (nil, entries[pid]?.front ?? false) }

    /// Without a linked window there is no telling when the app is ready, so only leaving it counts.
    mutating func finished(_ pid: pid_t, linked: Bool, now: ContinuousClock.Instant = .now) {
        if linked { entries[pid]?.until = now + Self.grace }
    }

    mutating func activated(_ pid: pid_t) {
        entries = entries.filter { $0.key == pid || !$0.value.front }
        entries[pid]?.front = true
    }

    func holds(_ pid: pid_t, now: ContinuousClock.Instant = .now) -> Bool {
        guard let entry = entries[pid] else { return false }
        return entry.until.map { now < $0 } ?? true
    }
}

/// Links the window that the user brings forward and keeps in front for a moment.
@MainActor
final class AutomaticLinkService {
    static let enabledKey = "automaticLinksEnabled"

    private let defaults: UserDefaults
    private var task: Task<Void, Never>?
    private var token = 0
    private var look: Task<Void, Never>?
    private var settling: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    var gate = AutomaticLinkGate()
    var standing = StandingWindow<ManagedWindow>()
    var reopened = ReopenedApps()
    var unlinking = UnlinkRequest<ManagedWindow>()
    var watch: FocusWatch?
    private(set) var log = LinkLog()
    /// The app whose window is being followed, if any.
    private(set) var checking: pid_t?
    /// When that app last reported a change, and whether a window came back from the Dock.
    private(set) var event = ContinuousClock.now
    private(set) var broughtBack = false
    /// The workspace's position, for the log.
    var workspace: () -> Int = { 0 }

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// On unless explicitly turned off.
    var enabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
    func setEnabled(_ value: Bool) { defaults.set(value, forKey: Self.enabledKey) }

    /// Reprise is acting. Drops a window that has not been in front long enough yet.
    func pause(input: @escaping @MainActor () -> InputCount = { .current() }) {
        cancel(.interrupted)
        gate.mark(input())
        settling?.cancel()
        settling = Task { @MainActor in
            do { try await Task.sleep(for: AutomaticLinkGate.settling) } catch { return }
            gate.settle(input())
        }
    }

    /// Call after a switch. Notes which window is in front once focus has settled. `returned` is told about a window
    /// that the switch had hidden and that is in front anyway, since only the user can have brought it back.
    func switched(_ front: @escaping @MainActor () -> (window: ManagedWindow, pid: pid_t)?,
                  returned: @escaping @MainActor (ManagedWindow) -> Bool = { _ in false }) {
        standing.set(nil, pid: nil)
        look?.cancel()
        look = Task { @MainActor in
            do { try await Task.sleep(for: AutomaticLinkGate.settling) } catch { return }
            let found = front()
            if let found, returned(found.window) { return }
            standing.set(found?.window, pid: found?.pid)
        }
    }

    /// Reprise's own dial or dialog came forward. The window behind it comes back when that closes.
    func ownActivation(_ behind: @escaping @MainActor () -> (window: ManagedWindow, pid: pid_t)?) {
        // A window that is being followed was chosen before. The check waits for the dialog to close.
        guard checking == nil else { return }
        look?.cancel()
        look = Task { @MainActor in
            guard !Task.isCancelled, let found = behind() else { return }
            standing.set(found.window, pid: found.pid)
        }
    }

    func count(_ code: LeftoverCode) { log.add(code) }
    func count(_ code: RestoreCode, for key: String) { log.add(code, for: key) }
    func count(missed: [NoteGap: Int]) { log.missed = missed }
    func count(returned: Int = 0, lost: Int = 0) { log.add(returned: returned, lost: lost) }

    /// A window went out of view, so coming back is a new choice.
    func putAway() { standing.set(nil, pid: nil) }

    func cancel(_ code: LinkRefusalCode) {
        guard checking != nil else { return }
        task?.cancel()
        task = nil
        checking = nil
        log.add(code, workspace: workspace())
    }

    /// Reports from the app that is being followed never start over, since some apps send many for one window.
    func follow(_ pid: pid_t, broughtBack: Bool, now: ContinuousClock.Instant = .now,
                _ work: @escaping @MainActor () async -> LinkOutcome) {
        event = now
        guard checking != pid else {
            self.broughtBack = self.broughtBack || broughtBack
            return
        }
        cancel(.leftFront)
        checking = pid
        self.broughtBack = broughtBack
        token += 1
        let current = token
        task = Task { @MainActor in
            let outcome = await work()
            guard token == current, checking != nil else { return }
            checking = nil
            task = nil
            if case .refused(let code) = outcome { log.add(code, workspace: workspace()) }
            else { log.add(nil, workspace: workspace()) }
        }
    }

    /// An app that did not answer is asked again for as long as it is in front.
    func watch(_ app: NSRunningApplication?) {
        retry?.cancel()
        guard let watch, !watch.follow(app) else { return }
        retry = Task { @MainActor in
            for _ in 0..<10 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                if watch.follow(app) { return }
            }
        }
    }

    func stop() {
        cancel(.interrupted)
        look?.cancel()
        settling?.cancel()
        retry?.cancel()
        watch?.stop()
    }

    #if DEBUG
    func waitForCurrent() async { await task?.value }
    func waitForLook() async { await look?.value }
    func waitForSettling() async { await settling?.value }
    #endif
}

extension AppDelegate {
    /// Follows the setting. Call once the catalogue is open.
    func startAutomaticLinks() {
        desktop.linksAutomatically = automaticLinks.enabled
        automaticLinks.workspace = { [weak self] in
            guard let desktop = self?.desktop else { return 0 }
            return desktop.book.projects.firstIndex { $0.id == desktop.active.id } ?? 0
        }
        automaticLinks.pause()
        automaticLinks.watch = FocusWatch(minimized: { [weak self] in
            // macOS now brings another window forward, which nobody has chosen. Unlinked windows are only seen here.
            // The windows that a switch has just put away are reported late and must not extend its pause.
            guard let service = self?.automaticLinks, !service.gate.isSettling() else { return }
            service.pause()
            service.putAway()
        }, changed: { [weak self] restored in
            guard let self else { return }
            if let pid = automaticLinks.watch?.pid { leftoverCameForward { $0.focusChanged(in: pid, input: .current()) } }
            focusChanged(broughtBack: restored)
        })
        followFrontmost()
    }

    func setLinksAutomatically(_ value: Bool) {
        automaticLinks.setEnabled(value)
        desktop.linksAutomatically = value
        if !value { desktop.forgetRemembered() }
        automaticLinks.pause()
        followFrontmost()
        followLinkedApps()
    }

    /// Also called when access has been granted.
    func followFrontmost() {
        let app = NSWorkspace.shared.frontmostApplication
        automaticLinks.watch(desktop.linksAutomatically && app?.activationPolicy == .regular ? app : nil)
    }

    /// Call last in a switch.
    func noteStandingWindow() {
        automaticLinks.switched({
            NSWorkspace.shared.frontmostApplication.flatMap(Self.window(inFrontOf:))
        }, returned: { [weak self] window in
            guard let self, desktop.wasPutAway(window) else { return false }
            focusChanged(broughtBack: true)
            return true
        })
    }

    private static func window(inFrontOf app: NSRunningApplication) -> (window: ManagedWindow, pid: pid_t)? {
        guard ManagedWindow.trusted, WorkspaceCycle.eligible(app), let window = try? ManagedWindow.focused(in: app),
              (try? window.minimized()) == false else { return nil }
        return (window, app.processIdentifier)
    }

    func automaticAppActivated(_ app: NSRunningApplication) {
        guard desktop != nil else { return }
        if app != .current { automaticLinks.unlinking.activated() }
        guard desktop.linksAutomatically else { return }
        guard app != .current else {
            if let behind = lastFrontApp { automaticLinks.ownActivation { Self.window(inFrontOf: behind) } }
            return
        }
        followFrontmost()
        // A launcher or menu bar tool is a way to another window, not a stay in one.
        guard app.activationPolicy == .regular else { return }
        lastFrontApp = app
        automaticLinks.standing.activated(app.processIdentifier)
        automaticLinks.reopened.activated(app.processIdentifier)
        focusChanged(broughtBack: false)
    }

    private func focusChanged(broughtBack: Bool) {
        let service = automaticLinks
        guard let desktop, desktop.linksAutomatically, ManagedWindow.trusted,
              let app = NSWorkspace.shared.frontmostApplication, app != .current,
              app.activationPolicy == .regular, ProcessStart.of(app) != nil else { return }
        let pid = app.processIdentifier, visit = desktop.visit
        // Windows that Reprise opens are linked by the command that opens them.
        guard !ResumeService.shared.isOpening(app.bundleIdentifier), !service.reopened.holds(pid), !opening else {
            service.follow(pid, broughtBack: broughtBack) { .refused(.reopened) }
            return
        }
        service.follow(pid, broughtBack: broughtBack) { [weak self] in
            guard let self else { return .refused(.interrupted) }
            return await linkCheck(for: app, visit: visit).run()
        }
    }

    private func linkCheck(for app: NSRunningApplication, visit: UUID) -> LinkCheck<ManagedWindow> {
        LinkCheck(judge: { [weak self] in
            guard let service = self?.automaticLinks else { return .refuse(.interrupted) }
            let launching = ProcessStart.of(app).map { -$0.timeIntervalSinceNow < AutomaticLinkGate.launching } ?? false
            return service.gate.verdict(event: service.event, launching: launching, broughtBack: service.broughtBack,
                                        input: .current())
        }, place: { [weak self] in
            guard let self, desktop.linksAutomatically, desktop.visit == visit else { return .changed }
            guard let front = NSWorkspace.shared.frontmostApplication else { return .gone }
            if front.isEqual(app) { return .here }
            return front == .current || front.activationPolicy != .regular ? .own : .gone
        }, busy: { [weak self] in
            self?.automaticLinksBusy ?? false
        }, focused: { [weak self] in
            guard let window = try? ManagedWindow.focused(in: app) else { return nil }
            self?.automaticLinks.unlinking.seen(window, same: { $0.same(as: $1) })
            self?.desktop.forgetClosed(in: app)
            return window
        }, same: { $0.same(as: $1) }, standing: { [weak self] window in
            guard let service = self?.automaticLinks else { return true }
            if service.broughtBack {
                service.putAway()
                return false
            }
            return !service.standing.isPassed(by: window, same: { $0.same(as: $1) })
        }, link: { [weak self] window in
            guard let self else { return .refused(.interrupted) }
            // Nobody asked for this link, so a failure shows no dialog and changes nothing.
            let outcome = window.isModal ? LinkOutcome.refused(.dialog) : desktop.linkAutomatically(window)
            if case .linked(let text) = outcome { inform(text, near: window) }
            return outcome
        }, pause: { try await Task.sleep(for: $0) })
    }

    private var automaticLinksBusy: Bool {
        // A drag may end in a zone, which links the window by itself.
        opening || modal || reviewingDialogs || menuOpen || dial.visible || palette.visible || zonePicker.active
            || NSEvent.pressedMouseButtons != 0
    }
}
