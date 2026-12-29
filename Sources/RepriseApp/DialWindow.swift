import AppKit
import RepriseCore
import RepriseMac

/// One app in a workspace's fan. Holds what Reprise already knows, never a window title.
struct DialWindow {
    let app: String
    var bundleID: String?
    /// As shown to the user, from 1.
    var zone: Int?
    var pinned = false
    var shared = false
    var icon: NSImage?
    /// The linked window, or nil for a linked app without a window here.
    var handle: AnyObject?
    /// Only for an app without a window here.
    var running = false
    /// Order in which the windows became known. Unlike the focus order, it never changes.
    var serial = 0
    /// Set only when the app has several windows in the workspace.
    var number: Int?
    /// A project's own Edge, which shares its identifier with the ordinary one.
    var ownKey: String?

    /// Matches `DialApp.key`.
    var key: String? { ownKey ?? bundleID?.lowercased() }
    var refusal: DialRefusal? { ownKey != nil ? .project : pinned ? .pinned : nil }

    var closed: Bool { handle == nil }
    var name: String { app + (number.map { " \($0)" } ?? "") }

    /// For the hub and VoiceOver.
    var detail: String {
        [zone.map { "Zon \($0)" }, pinned ? "Fäst" : nil, closed ? (running ? "Inget kopplat fönster" : "Stängd app") : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    func announcement(_ index: Int, of count: Int) -> String {
        [name, zone.map { "zon \($0)" } ?? "utan zon", pinned ? "fäst" : nil, closed ? (running ? "inget kopplat fönster, visas" : "stängd, öppnas") : "öppen",
         "\(index + 1) av \(count)"].compactMap { $0 }.joined(separator: ", ")
    }

    /// Zones come first, in order, so that the fan resembles the desktop and keeps its places between openings.
    static func arranged(_ windows: [Self]) -> [Self] {
        let sorted = windows.sorted {
            ($0.zone ?? .max, $0.closed ? 1 : 0, $0.serial, $0.app) < ($1.zone ?? .max, $1.closed ? 1 : 0, $1.serial, $1.app)
        }
        let numbers = WindowNumbers.assign(sorted.map(\.app))
        return zip(sorted, numbers).map { window, number in
            var next = window
            next.number = number
            return next
        }
    }
}

/// Tells several windows of one app apart. The menu and the dial use the same order and so the same numbers.
enum WindowNumbers {
    static func assign(_ apps: [String]) -> [Int?] {
        let totals = Dictionary(apps.map { ($0, 1) }, uniquingKeysWith: +)
        var seen: [String: Int] = [:]
        return apps.map { app in
            guard totals[app, default: 0] > 1 else { return nil }
            seen[app, default: 0] += 1
            return seen[app]
        }
    }
}

/// Names and icons of apps by bundle identifier. Reading an icon can take several milliseconds.
@MainActor
final class AppIcons {
    struct Entry {
        let name: String
        let icon: NSImage
    }

    static let shared = AppIcons()
    private var entries: [String: Entry] = [:]
    private let load: (String) -> Entry?

    init(load: @escaping (String) -> Entry? = AppIcons.installed) { self.load = load }

    /// Nil if the app is not installed. That is looked up again each time.
    func entry(for bundleID: String) -> Entry? {
        let key = bundleID.lowercased()
        if let entry = entries[key] { return entry }
        let entry = load(bundleID)
        entries[key] = entry
        return entry
    }

    nonisolated static func installed(_ bundleID: String) -> Entry? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return Entry(name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name,
                     icon: NSWorkspace.shared.icon(forFile: url.path))
    }
}

extension DialItem {
    /// Without windows whose app has nothing in view. They have been closed or put away and are not open here.
    @MainActor
    func inView(_ shown: (AnyObject) -> Bool) -> Self {
        var next = self
        next.windows = DialWindow.arranged(windows.filter { $0.pinned || $0.handle.map(shown) ?? true })
        return next
    }

    /// Adds linked apps without a window here, running or not. An app with a window here is never listed as closed.
    @MainActor
    func adding(_ rules: [DurableLink], running: (String) -> Bool, removed: (String) -> Bool,
                icons: AppIcons = .shared) -> Self {
        var next = self
        let shown = Set(windows.compactMap { $0.bundleID?.lowercased() })
        let closed = rules.compactMap { rule -> DialWindow? in
            let id = rule.app.bundleID
            guard rule.workspaces.contains(self.id), !shown.contains(id.lowercased()), !removed(id),
                  let entry = icons.entry(for: id) else { return nil }
            return DialWindow(app: entry.name, bundleID: id, zone: rule.zones[self.id].map { $0.index + 1 },
                              icon: entry.icon, running: running(id))
        }
        next.windows = DialWindow.arranged(windows + closed)
        return next
    }
}
