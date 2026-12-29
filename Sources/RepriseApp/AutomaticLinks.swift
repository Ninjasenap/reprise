import AppKit
import RepriseCore
import RepriseMac

/// Decides whether a focus change comes from the user. Lives in memory only and keeps no history.
struct AutomaticLinkGate {
    /// Input this long ago can still have caused the change. A new app may need time to open its window.
    static let recent = 10.0, launching = 30.0

    /// Input when Reprise last did something. A later focus change without new input comes from Reprise.
    private var baseline: UInt32?
    private var previous: pid_t?
    private var interrupted: pid_t?
    /// Changes before this time follow from a switch, whatever has been typed or clicked since.
    private var settled: ContinuousClock.Instant?

    /// Hiding and showing windows moves focus a moment after the switch.
    static let settling = Duration.milliseconds(500)

    mutating func switched(now: ContinuousClock.Instant = .now) { settled = now + Self.settling }

    /// Call after everything Reprise does that can move focus.
    mutating func mark(_ input: InputCount) {
        baseline = input.presses
        interrupted = nil
    }

    /// The press behind the latest mark has been counted by now.
    mutating func settle(_ input: InputCount) { baseline = input.presses }

    /// Reprise's own menu, dial or dialog came forward. Closing it returns to the app behind it.
    mutating func ownActivation() { interrupted = previous }

    mutating func accepts(pid: pid_t, activated: Bool, launching: Bool, input: InputCount,
                          now: ContinuousClock.Instant = .now) -> Bool {
        let returning = activated && interrupted == pid
        if activated {
            previous = pid
            interrupted = nil
        }
        guard !returning, input.presses != baseline, settled.map({ now >= $0 }) ?? true else { return false }
        return input.secondsSince <= (launching ? Self.launching : Self.recent)
    }
}

/// The window in front when a workspace became active. Staying there is not a choice, so typing or clicking in
/// it links nothing. It counts again once the user has been in another window.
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

/// Links the window that the user brings forward and keeps using for a moment.
@MainActor
final class AutomaticLinkService {
    static let enabledKey = "automaticLinksEnabled"
    /// A new window needs a moment before it is focused. Together they are about 1.5 seconds.
    static let settle = Duration.milliseconds(300), dwell = Duration.milliseconds(1200)
    static let retry = Duration.milliseconds(500), attempts = 20

    private let defaults: UserDefaults
    private var task: Task<Void, Never>?
    private var look: Task<Void, Never>?
    var gate = AutomaticLinkGate()
    var standing = StandingWindow<ManagedWindow>()
    var reopened = ReopenedApps()
    var watch: FocusWatch?

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// On unless explicitly turned off.
    var enabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
    func setEnabled(_ value: Bool) { defaults.set(value, forKey: Self.enabledKey) }

    /// Reprise is acting. Drops a window that has not been in front long enough yet.
    func pause() {
        cancel()
        gate.mark(.current())
    }

    /// Call after a switch. Notes which window is in front once focus has settled.
    func switched(_ front: @escaping @MainActor () -> (window: ManagedWindow, pid: pid_t)?) {
        gate.switched()
        standing.set(nil, pid: nil)
        look?.cancel()
        look = Task { @MainActor in
            do { try await Task.sleep(for: AutomaticLinkGate.settling) } catch { return }
            let found = front()
            standing.set(found?.window, pid: found?.pid)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    func start(_ work: @escaping @MainActor () async -> Void) {
        cancel()
        task = Task { @MainActor in await work() }
    }

    func stop() {
        cancel()
        look?.cancel()
        watch?.stop()
    }

    #if DEBUG
    func waitForCurrent() async { await task?.value }
    func waitForLook() async { await look?.value }
    #endif
}

extension AppDelegate {
    /// Follows the setting. Call once the catalogue is open.
    func startAutomaticLinks() {
        desktop.linksAutomatically = automaticLinks.enabled
        automaticLinks.gate.mark(.current())
        automaticLinks.watch = FocusWatch(minimized: { [weak self] in
            // macOS now brings another window forward, which nobody has chosen. Unlinked windows are only seen here.
            self?.automaticLinks.pause()
        }, changed: { [weak self] in
            guard let self else { return }
            if let pid = automaticLinks.watch?.pid { leftovers?.focusChanged(in: pid) }
            focusChanged(activated: false)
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
        automaticLinks.watch?.follow(desktop.linksAutomatically && app?.activationPolicy == .regular ? app : nil)
    }

    /// Call last in a switch.
    func noteStandingWindow() {
        automaticLinks.switched {
            guard ManagedWindow.trusted, let app = NSWorkspace.shared.frontmostApplication,
                  WorkspaceCycle.eligible(app), let window = try? ManagedWindow.focused(in: app),
                  (try? window.minimized()) == false else { return nil }
            return (window, app.processIdentifier)
        }
    }

    func automaticAppActivated(_ app: NSRunningApplication) {
        guard desktop != nil, desktop.linksAutomatically else { return }
        guard app != .current else {
            automaticLinks.cancel()
            automaticLinks.gate.ownActivation()
            return
        }
        automaticLinks.standing.activated(app.processIdentifier)
        automaticLinks.reopened.activated(app.processIdentifier)
        followFrontmost()
        focusChanged(activated: true)
    }

    private func focusChanged(activated: Bool) {
        let service = automaticLinks
        service.cancel()
        guard let desktop, desktop.linksAutomatically, ManagedWindow.trusted,
              let app = NSWorkspace.shared.frontmostApplication, WorkspaceCycle.eligible(app) else { return }
        let launching = app.launchDate.map { -$0.timeIntervalSinceNow < AutomaticLinkGate.launching } ?? false
        guard service.gate.accepts(pid: app.processIdentifier, activated: activated, launching: launching,
                                   input: .current()),
              // Windows that Reprise opens are linked by the command that opens them.
              !opening, !reviewingDialogs, !ResumeService.shared.isOpening(app.bundleIdentifier),
              !service.reopened.holds(app.processIdentifier) else { return }
        let visit = desktop.visit
        service.start { [weak self] in await self?.linkFocused(in: app, visit: visit) }
    }

    /// Every new focus change replaces this check.
    private func linkFocused(in app: NSRunningApplication, visit: UUID) async {
        func current() -> Bool {
            !Task.isCancelled && desktop.linksAutomatically && desktop.visit == visit
                && NSWorkspace.shared.frontmostApplication?.isEqual(app) == true
        }
        do { try await Task.sleep(for: AutomaticLinkService.settle) } catch { return }
        guard current(), let window = try? ManagedWindow.focused(in: app),
              automaticLinks.standing.isPassed(by: window, same: { $0.same(as: $1) }) else { return }
        do { try await Task.sleep(for: AutomaticLinkService.dwell) } catch { return }
        // A drag may end in a zone, which links the window by itself.
        for _ in 0..<AutomaticLinkService.attempts where automaticLinksBusy {
            do { try await Task.sleep(for: AutomaticLinkService.retry) } catch { return }
        }
        guard current(), !automaticLinksBusy, !window.isModal, window.stillFocused() else { return }
        // Nobody asked for this link, so a failure shows no dialog and changes nothing.
        if let notice = try? desktop.linkAutomatically(window) { inform(notice) }
    }

    private var automaticLinksBusy: Bool {
        opening || modal || reviewingDialogs || menuOpen || dial.visible || palette.visible || zonePicker.active
            || NSEvent.pressedMouseButtons != 0
    }
}
