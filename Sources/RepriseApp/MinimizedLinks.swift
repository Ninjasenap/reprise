import AppKit
import RepriseCore
import RepriseMac

/// Decides whether a minimized window was minimized by the user. When in doubt the answer is no, since a link that
/// remains costs less than one that disappears by itself.
struct MinimizeGate {
    /// Input this long ago can still be the cause. The animation has to end first, and a slow app answers late.
    static let recent = 3.0
    /// Nothing counts this soon after Reprise, a display or the system has acted.
    static let quiet = Duration.seconds(2)

    private var baseline: UInt32?
    private var until: ContinuousClock.Instant?
    /// Changes with every mark.
    private(set) var generation: UInt64 = 0

    mutating func mark(_ input: InputCount, now: ContinuousClock.Instant = .now) {
        baseline = input.presses
        until = now + Self.quiet
        generation &+= 1
    }

    /// The press behind the latest mark has been counted by now. Does not extend the quiet time.
    mutating func settle(_ input: InputCount) { baseline = input.presses }

    func isQuiet(now: ContinuousClock.Instant = .now) -> Bool { until.map { now < $0 } ?? false }

    func accepts(_ input: InputCount, now: ContinuousClock.Instant = .now) -> Bool {
        input.presses != baseline && input.secondsSince <= Self.recent && !isQuiet(now: now)
    }
}

/// Zones of windows that were unlinked by being minimized. Lives only in this run.
struct MinimizedZones<Handle> {
    private struct Entry {
        let window: Handle
        let workspace: UUID
        let zone: SharedZone
        /// What was saved for the app here afterwards. A difference means a later choice.
        let saved: SharedZone?
    }

    private let same: (Handle, Handle) -> Bool
    private var entries: [Entry] = []

    init(same: @escaping (Handle, Handle) -> Bool) { self.same = same }

    mutating func keep(_ zone: SharedZone?, of window: Handle, in workspace: UUID, saved: SharedZone?) {
        forget(window, in: workspace)
        if let zone { entries.append(Entry(window: window, workspace: workspace, zone: zone, saved: saved)) }
    }

    mutating func forget(_ window: Handle, in workspace: UUID) {
        entries.removeAll { $0.workspace == workspace && same($0.window, window) }
    }

    /// The zone to give back, at most once.
    mutating func take(_ window: Handle, in workspace: UUID, saved: SharedZone?) -> SharedZone? {
        let entry = entries.first { $0.workspace == workspace && same($0.window, window) }
        forget(window, in: workspace)
        return entry?.saved == saved ? entry?.zone : nil
    }

    mutating func prune(where ended: (Handle) -> Bool) { entries.removeAll { ended($0.window) } }
}

extension Desktop {
    enum MinimizedOutcome: Equatable {
        case unlinked(String)
        /// The window is linked here but does not read as minimized yet.
        case waiting
        case ignored
    }

    /// Whether the link may end. `minimized` and `hidden` are fresh reads, nil if the app did not answer.
    static func minimizedOutcome<Handle: AnyObject>(
        of window: Handle, in active: UUID, group: WindowGroup<Handle>, reserved: Bool, ended: Bool,
        minimized: () -> Bool?, hidden: () -> Bool?
    ) -> MinimizedOutcome? {
        // A window that Reprise has minimized, or may have, is not the user's choice.
        guard group.isMember(window, of: active), !group.isPinned(window), group.unowned(window),
              !reserved, !ended else { return .ignored }
        guard minimized() == true else { return .waiting }
        guard hidden() == false else { return .ignored }
        // The reads can block and let something else happen.
        return group.isMember(window, of: active) && group.unowned(window) ? nil : .ignored
    }

    /// Ends the link to one workspace. The window is out of view already, in the Dock or with its hidden app.
    /// Returns the zone it had there.
    static func unlinkMinimized<Handle: AnyObject>(
        _ window: Handle, from active: UUID, group: WindowGroup<Handle>, inDock: Bool = true
    ) throws -> SharedZone? {
        let zone = group.zone(of: window, in: active)
        guard try group.unlink(window, from: active) else { throw Problem.changed }
        if inDock { group.claimMinimized(window) }
        return zone
    }

    /// Every app with a linked window, each listed once.
    var linkedApplications: [NSRunningApplication] {
        linkedWindows.reduce(into: []) { found, window in
            if !found.contains(where: { $0.isEqual(window.application) }) { found.append(window.application) }
        }
    }
}

/// Watches linked apps for windows that the user minimizes.
@MainActor
final class MinimizedLinkService {
    static let enabledKey = "unlinksMinimizedWindows"
    /// Some apps report before the window counts as minimized.
    static let retry = Duration.milliseconds(300)

    private let defaults: UserDefaults
    var gate = MinimizeGate()
    var watch: MinimizeWatch?
    /// Looks once more at linked windows that are out of view.
    var recheck: RestoreSchedule?
    /// Sleep, a lock or a change of displays since the last look.
    var interrupted = false
    /// Apps that were hidden while Reprise was acting.
    var ours: Set<pid_t> = []
    /// What currently keeps the user away from the screen.
    private var away: Set<String> = []
    private var update: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// On unless explicitly turned off.
    var enabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
    func setEnabled(_ value: Bool) { defaults.set(value, forKey: Self.enabledKey) }

    /// Reprise, a display or the system is acting.
    func pause() { gate.mark(.current()) }

    enum Fate: Equatable { case later, show, unlink, keep }

    /// What happens to a linked window that is out of view.
    static func fate(arriving: Bool, protected: Bool, unlinks: Bool) -> Fate {
        if arriving { return .later }
        if protected { return .show }
        return unlinks ? .unlink : .keep
    }

    private static let pairs: [Notification.Name: String] = [
        NSWorkspace.didWakeNotification: "sleep", NSWorkspace.willSleepNotification: "sleep",
        NSWorkspace.screensDidWakeNotification: "screens", NSWorkspace.screensDidSleepNotification: "screens",
        NSWorkspace.sessionDidBecomeActiveNotification: "session",
        NSWorkspace.sessionDidResignActiveNotification: "session"
    ]
    var isSuspended: Bool { !away.isEmpty }

    func note(_ name: Notification.Name) {
        guard let kind = Self.pairs[name] else { return }
        let leaves = [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                      NSWorkspace.sessionDidResignActiveNotification].contains(name)
        if leaves { away.insert(kind) } else { away.remove(kind) }
    }

    /// Many changes at once lead to a single update.
    func schedule(_ work: @escaping @MainActor () -> Void) {
        guard update == nil else { return }
        update = Task { @MainActor in
            update = nil
            work()
        }
    }

    func stop() {
        update?.cancel()
        recheck?.cancel()
        watch?.stop()
    }

    #if DEBUG
    func waitForUpdate() async { await update?.value }
    #endif
}

extension AppDelegate {
    func startMinimizedLinks() {
        minimizedLinks.pause()
        minimizedLinks.watch = MinimizeWatch { [weak self] in self?.windowMinimized($0) }
        desktop.linksChanged = { [weak self] in
            self?.minimizedLinks.schedule { [weak self] in self?.followLinkedApps() }
        }
        minimizedLinks.recheck = RestoreSchedule(state: { [weak self] in self?.viewState ?? .drop },
                                                 action: { [weak self] in self?.checkView() })
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(systemInterrupted(_:)), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(appHidden(_:)),
                           name: NSWorkspace.didHideApplicationNotification, object: nil)
        followLinkedApps()
    }

    @objc private func systemInterrupted(_ notification: Notification) {
        minimizedLinks.note(notification.name)
        viewInterrupted()
    }

    /// Whatever goes out of view now has not been put away by the user.
    func viewInterrupted() {
        minimizedLinks.pause()
        minimizedLinks.interrupted = true
        minimizedLinks.recheck?.request(after: .seconds(3))
    }

    func setUnlinksMinimized(_ value: Bool) {
        minimizedLinks.setEnabled(value)
        minimizedLinks.pause()
        followLinkedApps()
    }

    /// Without automatic linking, a window would not come back by being brought forward. So both must be on.
    private var unlinksMinimized: Bool { desktop?.linksAutomatically == true && minimizedLinks.enabled }

    /// Also called when access has been granted.
    func followLinkedApps() {
        // The dial shows these icons and must open without reading them.
        if minimizedLinks.watch != nil { loadDialIcons() }
        minimizedLinks.watch?.follow(unlinksMinimized ? desktop.linkedApplications : [])
    }

    private func loadDialIcons() {
        let saved = (try? RestoreService.shared.store.load())?.map(\.app.bundleID) ?? []
        for id in Set(desktop.linkedApplications.compactMap(\.bundleIdentifier) + saved) {
            _ = AppIcons.shared.entry(for: id)
        }
    }

    /// Unlike a focus change, this names the exact window. Which app is in front does not matter.
    private func windowMinimized(_ matches: @escaping @MainActor (ManagedWindow) -> Bool) {
        guard unlinksMinimized else { return }
        if minimizedLinks.gate.accepts(.current()), !minimizedLinksBusy {
            // macOS now moves focus to another window, which nobody has chosen.
            automaticLinks.pause()
            automaticLinks.putAway()
            if unlinkIfMinimized(matches) { return }
        }
        // A linked window is always in view, so whatever the reason was, it is looked at again.
        minimizedLinks.recheck?.request(after: MinimizedLinkService.retry)
    }

    /// False if the window may need another moment. Nobody asked for this, so a failure shows no dialog.
    private func unlinkIfMinimized(_ matches: (ManagedWindow) -> Bool) -> Bool {
        do {
            switch try desktop.unlinkMinimized(matches, blocked: isArriving) {
            case .waiting: return false
            case .ignored: break
            case .unlinked(let text): inform(text)
            }
        } catch { inform(error.localizedDescription) }
        return true
    }

    func isArriving(_ app: NSRunningApplication) -> Bool {
        ResumeService.shared.isOpening(app.bundleIdentifier) || automaticLinks.reopened.holds(app.processIdentifier)
    }

    /// Command + H counts as minimizing. A hide that comes from Reprise itself is taken back instead.
    @objc private func appHidden(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app != .current, desktop.linkedApplications.contains(where: { $0.isEqual(app) }) else { return }
        if minimizedLinks.gate.isQuiet() { minimizedLinks.ours.insert(app.processIdentifier) }
        minimizedLinks.recheck?.request(after: MinimizedLinkService.retry)
    }

    private var viewState: RestoreSchedule.State {
        guard desktop != nil, ManagedWindow.trusted else { return .drop }
        return minimizedLinksBusy || minimizedLinks.gate.isQuiet() || minimizedLinks.isSuspended
            || NSEvent.pressedMouseButtons != 0 ? .wait : .ready
    }

    /// Every window linked to the active workspace is in view, or it is not linked there. After sleep, a lock or a
    /// change of displays the windows are brought out. Otherwise they have been put away and are unlinked.
    private func checkView() {
        let service = minimizedLinks
        let (interrupted, ours) = (service.interrupted, service.ours)
        service.interrupted = false
        service.ours = []
        let unlinks = unlinksMinimized
        var notes: [String] = [], later = false, shown = false
        for window in desktop.linkedOutOfView() {
            let app = window.application
            switch MinimizedLinkService.fate(arriving: isArriving(app), protected: interrupted
                                                || ours.contains(app.processIdentifier), unlinks: unlinks) {
            case .later:
                later = true
                if ours.contains(app.processIdentifier) { service.ours.insert(app.processIdentifier) }
                if interrupted { service.interrupted = true }
            case .show:
                if !shown { quietFocus() }
                shown = true
                try? desktop.bringOut(window)
            case .unlink:
                do { notes.append(try desktop.unlinkAway(window)) } catch { notes.append(error.localizedDescription) }
            case .keep: break
            }
        }
        if shown { quietFocus() }
        if !notes.isEmpty { automaticLinks.putAway() }
        if let first = notes.first {
            inform(notes.count == 1 ? first : "\(notes.count) fönster är inte längre kopplade till \(desktop.active.name).")
        }
        if later { service.recheck?.request(after: .seconds(1)) }
    }

    /// Call after a switch. Windows that the user put away elsewhere come out where they are linked.
    func showLinkedWindows() {
        let visit = desktop.visit
        Task { @MainActor [weak self] in
            // The switch itself has to end first.
            try? await Task.sleep(for: .milliseconds(100))
            guard let self, desktop.visit == visit else { return }
            let windows = desktop.linkedOutOfView().filter { !self.isArriving($0.application) }
            guard !windows.isEmpty else { return }
            minimizedLinks.pause()
            for window in windows where (try? desktop.bringOut(window)) != nil {
                _ = desktop.placeReopened(window, input: .capture())
            }
            minimizedLinks.pause()
        }
    }

    private var minimizedLinksBusy: Bool {
        opening || modal || reviewingDialogs || menuOpen || dial.visible || palette.visible || zonePicker.active
    }
}
