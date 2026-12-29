import AppKit
import RepriseCore

/// Apps that can be linked. Reads names and property lists in the application folders and the list of running apps.
enum AssistantApps {
    struct Entry: Equatable, Sendable {
        let name: String
        let bundleID: String
        let url: URL
        /// Lives in the menu bar and has ordinary windows only at times.
        var menuBar = false
    }

    enum Match: Equatable {
        case found(Entry)
        case none
        case several([String])
    }

    /// Disk work. Call from a detached task.
    static func installed(home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [Entry] {
        var entries: [String: Entry] = [:]
        for folder in ["/Applications", home + "/Applications", "/System/Applications"] {
            collect(URL(fileURLWithPath: folder, isDirectory: true), depth: 0, into: &entries)
        }
        return entries.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func collect(_ folder: URL, depth: Int, into entries: inout [String: Entry]) {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
        else { return }
        for url in items {
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  values.isDirectory == true, values.isSymbolicLink != true else { continue }
            guard url.pathExtension == "app" else {
                if depth < 2 { collect(url, depth: depth + 1, into: &entries) }
                continue
            }
            let plain = URL(fileURLWithPath: url.path, isDirectory: true)
            guard let bundle = Bundle(url: plain), let id = bundle.bundleIdentifier, LinkPolicy.allows(id),
                  LinkPolicy.isStandardLocation(plain) else { continue }
            let info = bundle.infoDictionary ?? [:]
            guard !ResumePolicy.isBackground(info) else { continue }
            // The first folder wins, as when Reprise looks for the only copy of an app.
            if entries[id.lowercased()] == nil {
                entries[id.lowercased()] = Entry(name: name(of: plain), bundleID: id, url: plain,
                                                  menuBar: ResumePolicy.isMenuBar(info))
            }
        }
    }

    /// Apps that are running with a place in the Dock, wherever they are installed.
    @MainActor
    static func running() -> [Entry] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, app != .current, !app.isTerminated, let url = app.bundleURL,
                  let id = app.bundleIdentifier, LinkPolicy.allows(id) else { return nil }
            return Entry(name: name(of: url), bundleID: id, url: url)
        }
    }

    /// What can be linked now. A menu bar app counts only while it has a place in the Dock, or if it is `saved`.
    static func available(_ installed: [Entry], running: [Entry], saved: Set<String>) -> [Entry] {
        let active = Set(running.map { $0.bundleID.lowercased() })
        var known = Set(installed.map { $0.bundleID.lowercased() })
        let listed = installed.filter {
            let id = $0.bundleID.lowercased()
            return !$0.menuBar || active.contains(id) || saved.contains(id)
        }
        return (listed + running.filter { known.insert($0.bundleID.lowercased()).inserted })
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The entry of an app that is already linked. Two installed copies must not hide its name.
    @MainActor
    static func entry(of bundleID: String) -> Entry {
        let url = ResumeRunner.location(of: bundleID) ?? LinkedCopies.running(bundleID).first?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        guard let url else {
            return Entry(name: bundleID, bundleID: bundleID, url: URL(fileURLWithPath: "/Applications/\(bundleID).app"))
        }
        return Entry(name: name(of: url), bundleID: bundleID, url: url)
    }

    static func name(of url: URL) -> String {
        let shown = FileManager.default.displayName(atPath: url.path)
        return shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
    }

    /// An exact name or identifier wins. Otherwise a part of the name must point to a single app.
    static func match(_ query: String, in entries: [Entry]) -> Match {
        func fold(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        let wanted = fold(query.hasSuffix(".app") ? String(query.dropLast(4)) : query)
        guard !wanted.isEmpty else { return .none }
        func names(_ entry: Entry) -> [String] {
            [fold(entry.name), fold(entry.url.deletingPathExtension().lastPathComponent)]
        }
        if let entry = entries.first(where: { fold($0.bundleID) == wanted }) { return .found(entry) }
        let tests: [(Entry) -> Bool] = [
            { names($0).contains(wanted) },
            // "Word" means Microsoft Word, not an app with "password" in its name.
            { names($0).contains { $0.split(separator: " ").contains(Substring(wanted)) } },
            { names($0).contains { $0.contains(wanted) } },
        ]
        for test in tests {
            let hits = entries.filter(test)
            if hits.count == 1 { return .found(hits[0]) }
            if hits.count > 1 { return .several(hits.map(\.name)) }
        }
        return .none
    }
}
