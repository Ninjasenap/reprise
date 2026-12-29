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

    func accepts(_ input: InputCount, now: ContinuousClock.Instant = .now) -> Bool {
        input.presses != baseline && input.secondsSince <= Self.recent && (until.map { now >= $0 } ?? true)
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

    /// Ends the link to one workspace. The window is in the Dock already. Returns the zone it had there.
    static func unlinkMinimized<Handle: AnyObject>(
        _ window: Handle, from active: UUID, group: WindowGroup<Handle>
    ) throws -> SharedZone? {
        let zone = group.zone(of: window, in: active)
        guard try group.unlink(window, from: active) else { throw Problem.changed }
        group.claimMinimized(window)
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
    private var update: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// On unless explicitly turned off.
    var enabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
    func setEnabled(_ value: Bool) { defaults.set(value, forKey: Self.enabledKey) }

    /// Reprise, a display or the system is acting.
    func pause() { gate.mark(.current()) }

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
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(systemInterrupted), name: name, object: nil)
        }
        followLinkedApps()
    }

    @objc private func systemInterrupted() { minimizedLinks.pause() }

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
        guard unlinksMinimized, minimizedLinks.gate.accepts(.current()), !minimizedLinksBusy else { return }
        // macOS now moves focus to another window, which nobody has chosen.
        automaticLinks.pause()
        guard !unlinkIfMinimized(matches) else { return }
        let generation = minimizedLinks.gate.generation, visit = desktop.visit
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: MinimizedLinkService.retry)
            guard let self, self.unlinksMinimized, self.minimizedLinks.gate.generation == generation,
                  self.desktop.visit == visit, !self.minimizedLinksBusy else { return }
            _ = self.unlinkIfMinimized(matches)
        }
    }

    /// False if the window may need another moment. Nobody asked for this, so a failure shows no dialog.
    private func unlinkIfMinimized(_ matches: (ManagedWindow) -> Bool) -> Bool {
        do {
            switch try desktop.unlinkMinimized(matches, blocked: { app in
                ResumeService.shared.isOpening(app.bundleIdentifier)
                    || automaticLinks.reopened.holds(app.processIdentifier)
            }) {
            case .waiting: return false
            case .ignored: break
            case .unlinked(let text): inform(text)
            }
        } catch { inform(error.localizedDescription) }
        return true
    }

    private var minimizedLinksBusy: Bool {
        opening || modal || reviewingDialogs || menuOpen || dial.visible || palette.visible || zonePicker.active
    }
}
