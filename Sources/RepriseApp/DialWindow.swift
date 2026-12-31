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
    var appKey: AppKey? = nil
    /// Canonical key used when matching a resolved legacy entry against the top row of running apps.
    var resolvedKey: String? = nil

    /// Matches `DialApp.key`.
    var key: String? { ownKey ?? appKey?.dialKey ?? bundleID?.lowercased() }
    func matchesKey(_ dialKey: String) -> Bool { key == dialKey || resolvedKey == dialKey }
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

/// Names and icons of individual app copies. Reading an icon can take several milliseconds.
@MainActor
final class AppIcons {
    struct Entry {
        let name: String
        let icon: NSImage
    }

    static let shared = AppIcons()
    private var entries: [AppKey: Entry] = [:]
    private let load: @MainActor (AppKey) -> Entry?

    init(load: @escaping @MainActor (AppKey) -> Entry? = AppIcons.installed) { self.load = load }

    /// Retry a failed lookup on the next request.
    func entry(for key: AppKey) -> Entry? {
        if let entry = entries[key] { return entry }
        let entry = load(key)
        entries[key] = entry
        return entry
    }

    static func installed(_ key: AppKey) -> Entry? {
        let target: URL?
        if key.isLegacy {
            target = ResumeRunner.location(of: key.bundleID).flatMap { LinkPolicy.resolved($0) }
        } else {
            target = LinkPolicy.expandLocation(key.location).flatMap { url in
                guard let resolved = LinkPolicy.resolved(url),
                      Bundle(url: resolved)?.bundleIdentifier?.lowercased() == key.bundleID.lowercased()
                else { return nil }
                return resolved
            }
        }
        guard let url = target else { return nil }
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
    func adding(_ rules: [DurableLink], running: (LinkApp) -> Bool, removed: (LinkApp) -> Bool,
                icons: AppIcons = .shared, soleLocation: @MainActor (String) -> String? = {
                    ResumeRunner.location(of: $0).flatMap { LinkPolicy.canonicalLocation(of: $0) }
                }) -> Self {
        var next = self
        let exactKeys = Set(rules.map(\.key).filter { !$0.isLegacy })
        let shownKeys = Set(windows.filter { !$0.closed && $0.ownKey == nil }
            .compactMap { $0.appKey ?? $0.bundleID.map(AppKey.legacy) })
        let closed = rules.compactMap { rule -> DialWindow? in
            let key = rule.key
            guard rule.workspaces.contains(self.id), !shownKeys.contains(key) else { return nil }
            var resolvedKey: String?
            if key.isLegacy {
                guard let location = soleLocation(key.bundleID) else { return nil }
                let resolved = AppKey(bundleID: key.bundleID, location: location)
                guard !exactKeys.contains(resolved), !shownKeys.contains(resolved) else { return nil }
                resolvedKey = resolved.dialKey
            }
            guard !removed(rule.app), let entry = icons.entry(for: key) else { return nil }
            return DialWindow(app: entry.name, bundleID: key.bundleID, zone: rule.zones[self.id].map { $0.index + 1 },
                              icon: entry.icon, running: running(rule.app), appKey: key, resolvedKey: resolvedKey)
        }
        next.windows = DialWindow.arranged(windows + closed)
        return next
    }
}
