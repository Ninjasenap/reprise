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

    /// Call after everything Reprise does that can move focus.
    mutating func mark(_ input: InputCount) {
        baseline = input.presses
        interrupted = nil
    }

    /// Reprise's own menu, dial or dialog came forward. Closing it returns to the app behind it.
    mutating func ownActivation() { interrupted = previous }

    mutating func accepts(pid: pid_t, activated: Bool, launching: Bool, input: InputCount) -> Bool {
        let returning = activated && interrupted == pid
        if activated {
            previous = pid
            interrupted = nil
        }
        guard !returning, input.presses != baseline else { return false }
        return input.secondsSince <= (launching ? Self.launching : Self.recent)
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
    var gate = AutomaticLinkGate()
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
        watch?.stop()
    }

    #if DEBUG
    func waitForCurrent() async { await task?.value }
    #endif
}

extension AppDelegate {
    /// Follows the setting. Call once the catalogue is open.
    func startAutomaticLinks() {
        desktop.linksAutomatically = automaticLinks.enabled
        automaticLinks.gate.mark(.current())
        automaticLinks.watch = FocusWatch { [weak self] in self?.focusChanged(activated: false) }
        followFrontmost()
    }

    func setLinksAutomatically(_ value: Bool) {
        automaticLinks.pause()
        automaticLinks.setEnabled(value)
        desktop.linksAutomatically = value
        if !value { desktop.forgetRemembered() }
        followFrontmost()
    }

    /// Also called when access has been granted.
    func followFrontmost() {
        let app = NSWorkspace.shared.frontmostApplication
        automaticLinks.watch?.follow(desktop.linksAutomatically && app?.activationPolicy == .regular ? app : nil)
    }

    func automaticAppActivated(_ app: NSRunningApplication) {
        guard desktop != nil, desktop.linksAutomatically else { return }
        guard app != .current else {
            automaticLinks.cancel()
            automaticLinks.gate.ownActivation()
            return
        }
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
              !opening, !reviewingDialogs, !ResumeService.shared.isBusy else { return }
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
        guard current(), let window = try? ManagedWindow.focused(in: app) else { return }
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
            || ResumeService.shared.isBusy || NSEvent.pressedMouseButtons != 0
    }
}
