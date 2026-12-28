import AppKit
import RepriseCore
import RepriseMac

/// Selection rules for the workspace window switcher, free of desktop access.
@MainActor
enum WorkspaceCycle {
    enum Outcome: Equatable { case activated, unconfirmed, empty, interrupted }

    /// Every other position once, starting after the current one.
    static func order(count: Int, after current: Int?) -> [Int] {
        guard let current, (0..<count).contains(current) else { return Array(0..<count) }
        return (1..<count).map { (current + $0) % count }
    }

    /// Resolves slots lazily, so a key press only queries the apps it has to.
    /// Only unresolved slots are skipped. Activation may raise a window before it throws,
    /// so the cycle always stops after the first attempt, whatever its result.
    static func advance<Slot, Entry>(
        _ slots: [Slot], after current: Int?, uninterrupted: () -> Bool,
        resolve: (Slot) -> Entry?, activate: (Entry) throws -> Bool
    ) -> Outcome {
        for index in order(count: slots.count, after: current) {
            guard uninterrupted() else { return .interrupted }
            guard let entry = resolve(slots[index]) else { continue }
            guard uninterrupted() else { return .interrupted }
            let confirmed = (try? activate(entry)) ?? false
            guard uninterrupted() else { return .interrupted }
            return confirmed ? .activated : .unconfirmed
        }
        return uninterrupted() ? .empty : .interrupted
    }

    static func eligible(policy: NSApplication.ActivationPolicy, hidden: Bool, terminated: Bool,
                         launched: Bool, own: Bool) -> Bool {
        policy == .regular && !hidden && !terminated && launched && !own
    }

    static func eligible(_ app: NSRunningApplication) -> Bool {
        eligible(policy: app.activationPolicy, hidden: app.isHidden, terminated: app.isTerminated,
                 launched: app.launchDate != nil, own: app.processIdentifier == getpid())
    }

    /// Application names only. Window titles are never read.
    static func label(_ number: Int, app: String, linked: Bool, pinned: Bool) -> String {
        "\(number). \(app)" + (linked ? (pinned ? " · Fäst" : "") : " · Ej kopplat")
    }
}

extension WindowGroup {
    /// One window linked only to other workspaces excludes the app's unlinked windows.
    /// Pinned windows belong everywhere and do not make an app mixed.
    func cycleAllowsApplication(in active: UUID, belongs: (Handle) -> Bool) -> Bool {
        linked.allSatisfy { isMember($0, of: active) || isPinned($0) || !belongs($0) }
    }
}

extension Desktop {
    enum CycleSlot {
        case linked(Window)
        case application(NSRunningApplication)
    }

    struct CycleEntry {
        let window: Window
        /// Set only for an unlinked window. The app must stay eligible until activation.
        let application: NSRunningApplication?
    }

    /// Linked windows first, then apps in launch order. Cycling never changes the
    /// recorded focus order, which keeps the sequence stable between key presses.
    func cycleSlots() -> [CycleSlot] {
        let linked = menuSnapshot(display: nil, refresh: true).windows.map { CycleSlot.linked($0.handle) }
        let apps = NSWorkspace.shared.runningApplications
            .filter { WorkspaceCycle.eligible($0) && cycleAllows($0) }
            .sorted {
                ($0.launchDate ?? .distantPast, $0.processIdentifier)
                    < ($1.launchDate ?? .distantPast, $1.processIdentifier)
            }
        return linked + apps.map { .application($0) }
    }

    /// Reads only the app's own focused window. Other windows are never enumerated.
    func cycleEntry(for slot: CycleSlot) -> CycleEntry? {
        let entry: CycleEntry
        switch slot {
        case .linked(let window):
            entry = CycleEntry(window: window, application: nil)
        case .application(let app):
            guard WorkspaceCycle.eligible(app), let window = try? Window.focused(in: app) else { return nil }
            entry = CycleEntry(window: window, application: app)
        }
        return cycleReady(entry) ? entry : nil
    }

    /// Ownership is checked after the potentially blocking window reads.
    private func cycleReady(_ entry: CycleEntry) -> Bool {
        let window = entry.window
        guard (try? window.minimized()) == false, (try? window.applicationHidden()) == false,
              allowed(window) else { return false }
        guard let app = entry.application else { return cycleIncludes(window) }
        guard WorkspaceCycle.eligible(app), window.belongs(to: app), cycleAllows(app),
              !cycleLink(of: window).linked else { return false }
        // An unlinked Edge window may belong to another workspace's profile.
        return !browser.needsProfileCheck(window)
            || browser.permitsOrdinaryBinding(window, projects: book.projects.map(\.id))
    }

    /// Focuses the exact listed window, never a replacement. Returns whether focus was confirmed.
    func activateCycle(_ entry: CycleEntry, input: PlacementInput) throws -> Bool {
        guard Window.trusted else { throw Problem.noPermission }
        guard input.unchanged, cycleReady(entry),
              try entry.window.focusForSwitch(input) == .activated else { throw Problem.changed }
        return entry.window.switchFocusConfirmed() && input.unchanged
    }

    func cyclePosition(in slots: [CycleSlot]) -> Int? {
        if let current = try? front(),
           let index = slots.firstIndex(where: {
               if case .linked(let window) = $0 { return window === current }
               return false
           }) { return index }
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return slots.firstIndex {
            if case .application(let candidate) = $0 { return candidate.isEqual(app) }
            return false
        }
    }
}
