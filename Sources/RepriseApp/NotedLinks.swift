import AppKit
import RepriseCore
import RepriseMac

/// The links of one window when Reprise quit, by the identity that `HiddenWindow` gives it.
struct NotedLink: Codable, Equatable {
    struct Zone: Codable, Equatable {
        let workspace: UUID
        let display: String
        let template: ZoneTemplate
        let index: Int
        let fixed: Bool
    }

    let window: HiddenWindow
    let workspaces: [UUID]
    let zones: [Zone]

    init(window: HiddenWindow, plan: RestoreRules.Plan) {
        self.window = window
        workspaces = plan.workspaces.sorted { $0.uuidString < $1.uuidString }
        zones = plan.zones.sorted { $0.key.uuidString < $1.key.uuidString }.map {
            Zone(workspace: $0.key, display: $0.value.display, template: $0.value.template, index: $0.value.index,
                 fixed: $0.value.fixed)
        }
    }

    /// A damaged zone is left out. Zones apply only to linked workspaces.
    var plan: RestoreRules.Plan {
        let linked = Set(workspaces)
        let saved = zones.compactMap { zone in
            SharedZone(display: zone.display, template: zone.template, index: zone.index, fixed: zone.fixed)
                .map { (zone.workspace, $0) }
        }
        return .init(workspaces: linked, zones: Dictionary(saved.filter { linked.contains($0.0) },
                                                           uniquingKeysWith: { first, _ in first }))
    }

    /// Windows that look alike share their numbers. They are noted only if they also have the same links.
    static func list(_ windows: [(noted: [HiddenWindow], plan: RestoreRules.Plan)]) -> [NotedLink] {
        var plans: [HiddenWindow: RestoreRules.Plan] = [:], unclear: Set<HiddenWindow> = []
        for window in windows where !window.plan.workspaces.isEmpty {
            for entry in window.noted {
                if let other = plans[entry], other != window.plan { unclear.insert(entry) }
                plans[entry] = window.plan
            }
        }
        return plans.filter { !unclear.contains($0.key) }.map { NotedLink(window: $0.key, plan: $0.value) }
            .sorted { ($0.window.pid, $0.window.number) < ($1.window.pid, $1.window.number) }
    }
}

/// Gives the windows from before a restart exactly the links they had, also when an app has several. A window that
/// is not found is left to the saved link of its app.
@MainActor
final class NotedLinks<Window> {
    enum Outcome { case linked, skipped, later }

    private(set) var links: [NotedLink]

    init(_ links: [NotedLink]) { self.links = links }

    /// `find` gives the windows in view, each with the noted ones that it can be. Returns the number linked.
    func attempt(find: ([HiddenWindow]) -> [(window: Window, noted: [HiddenWindow])],
                 link: (Window, RestoreRules.Plan) -> Outcome) -> Int {
        let known = Dictionary(links.map { ($0.window, $0.plan) }, uniquingKeysWith: { first, _ in first })
        var done: Set<HiddenWindow> = [], count = 0
        for item in find(links.map(\.window)) {
            guard let first = item.noted.first, let plan = known[first],
                  item.noted.allSatisfy({ known[$0] == plan }) else { continue }
            switch link(item.window, plan) {
            case .later: continue
            case .linked: count += 1
            case .skipped: break
            }
            done.formUnion(item.noted)
        }
        links.removeAll { done.contains($0.window) }
        return count
    }
}

extension AppDelegate {
    /// Windows from before the restart remain to be linked or put away.
    var startsUp: Bool { leftovers != nil || notedLinks != nil }

    /// Links come first, so that a window that belongs here is not put away.
    func restoreAfterQuit(before rules: [DurableLink] = []) {
        restoreNotedLinks()
        hideLeftovers(before: rules)
    }

    /// Gives the windows in view the links that the note or the record holds for them. A window that gets none to
    /// the active workspace is handed on to be put away. `beforeSwitch` is for the moment before a switch that the
    /// user has chosen: the dial may still be open and its click still down, and nothing here moves a window.
    func restoreNotedLinks(beforeSwitch: Bool = false) {
        guard let noted = notedLinks, restoreContext() != nil, !ManagedWindow.screenLocked,
              beforeSwitch || (!coversDesktop && NSEvent.pressedMouseButtons == 0) else { return }
        var seen: [(window: ManagedWindow, noted: [HiddenWindow])] = [], elsewhere: [HiddenWindow] = []
        let unlinked = recordOnly.isEmpty ? [:] : desktop.unlinkedWorkspaces()
        let count = noted.attempt(find: {
            seen = ManagedWindow.find($0)
            return seen
        }, link: { window, plan in
            let entries = seen.first(where: { $0.window === window })?.noted ?? []
            // The note was written at an orderly quit and is given back as it is. Only the record can be older
            // than a workspace where the app has been unlinked since.
            let outcome = desktop.restoreNoted(window, plan: plan,
                                               unlinked: entries.contains(where: recordOnly.contains) ? unlinked : [:])
            guard outcome == .linked, !entries.isEmpty else { return outcome }
            // The record can hold this window from now on without another look.
            if entries.count == 1 { desktop.noteNumber(entries[0], of: window) }
            if !desktop.staysHere(window) { elsewhere += entries }
            return outcome
        })
        leftovers?.add(elsewhere)
        if count > 0 { automaticLinks.count(returned: count) }
        if noted.links.isEmpty { notedLinks = nil }
    }

    /// Called before a switch that the user has chosen. Until the saved links have been looked at once, a switch
    /// would take every window for unlinked and hide it, and a hidden app is passed over when links are restored.
    /// First the windows that are named one by one get their links. Then the apps whose saved link includes the
    /// workspace are returned, for the switch to leave their windows in view. Opens nothing and asks no app more
    /// than the look for the named windows does.
    func seeWindowsBeforeSwitch(to target: UUID, service: RestoreService) -> Set<pid_t> {
        guard !sawSavedLinks, ManagedWindow.trusted else { return [] }
        restoreNotedLinks(beforeSwitch: true)
        // Without automatic linking a switch hides no unlinked window.
        guard desktop.linksAutomatically, let rules = try? service.store.load() else { return [] }
        let linked = desktop.linkedProcesses()
        return Self.awaited(rules, target: target, removed: { desktop.wasRemoved($0, from: target) }) { rule in
            guard let process = restoreProcess(rule.app.bundleID, onlyInstalled: false),
                  !service.isSettled(rule, process), !linked.contains(process.processIdentifier) else { return nil }
            return process.processIdentifier
        }
    }

    /// The processes of the apps that are saved on `target` and not unlinked there in this run. `process` gives
    /// the one running copy of an app, if its link still waits to be restored.
    static func awaited(_ rules: [DurableLink], target: UUID, removed: (String) -> Bool,
                        process: (DurableLink) -> pid_t?) -> Set<pid_t> {
        Set(rules.filter { $0.workspaces.contains(target) && !removed($0.app.bundleID) }.compactMap(process))
    }
}
