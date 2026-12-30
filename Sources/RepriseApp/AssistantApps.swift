import AppKit
import RepriseCore

/// Apps that can be linked. Reads names and property lists in the application folders and the list of running apps.
enum AssistantApps {
    struct Entry: Equatable, Sendable {
        /// What Reprise and an assistant call the app. Usually the name that macOS shows.
        var name: String
        let bundleID: String
        let url: URL
        /// Lives in the menu bar and has ordinary windows only at times.
        var menuBar = false
        /// The name that macOS shows, when `name` is the file's name instead because several apps share it.
        var shared: String?

        /// The name of the bundle file. Two apps in one folder never share it.
        var file: String { AssistantText.line(url.deletingPathExtension().lastPathComponent) }
    }

    enum Match: Equatable {
        case found(Entry)
        case none
        /// Names to ask about. Those that are alike carry their identifiers.
        case several([String])
    }

    /// A folder to read. With `names`, only those bundles directly in it.
    struct Source: Equatable, Sendable {
        let folder: String
        var names: [String]?
    }

    /// The folders where `LinkPolicy` lets an app have a saved link. Beside Finder lie about a hundred helpers that
    /// nobody links by name, so only Finder is taken from there.
    static func sources(home: String) -> [Source] {
        [.init(folder: "/Applications"), .init(folder: home + "/Applications"), .init(folder: "/System/Applications"),
         .init(folder: LinkPolicy.cryptexApplications), .init(folder: LinkPolicy.coreServices + "/Applications"),
         .init(folder: LinkPolicy.coreServices, names: ["Finder.app"])]
    }

    /// Disk work. Call from a detached task.
    static func installed(home: String = LinkPolicy.home) -> [Entry] {
        installed(from: sources(home: home)) { LinkPolicy.resolved($0, home: home) }
    }

    /// The first folder wins, as when Reprise looks for the only copy of an app. `place` gives the bundle to list
    /// for a path, or nil if no link may be saved for an app there.
    static func installed(from sources: [Source], place: (URL) -> URL?) -> [Entry] {
        var entries: [String: Entry] = [:]
        for source in sources {
            let folder = URL(fileURLWithPath: source.folder, isDirectory: true)
            collect(folder, names: source.names, depth: 0, place: place, into: &entries)
        }
        return distinct(Array(entries.values)).sorted(by: inOrder)
    }

    private static func inOrder(_ first: Entry, _ second: Entry) -> Bool {
        let order = first.name.localizedStandardCompare(second.name)
        return order == .orderedSame ? first.bundleID < second.bundleID : order == .orderedAscending
    }

    /// A link to a folder is skipped. A link to an app is listed only where `place` follows it, which the policy
    /// does for `/Applications/Safari.app` alone. The entry then names the real bundle.
    private static func collect(_ folder: URL, names: [String]?, depth: Int, place: (URL) -> URL?,
                                into entries: inout [String: Entry]) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let items = names?.map { folder.appendingPathComponent($0, isDirectory: true) }
            ?? (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                             options: [.skipsHiddenFiles])) ?? []
        for url in items {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            let linked = values.isSymbolicLink == true
            guard url.pathExtension == "app" else {
                if names == nil, depth < 2, values.isDirectory == true, !linked {
                    collect(url, names: nil, depth: depth + 1, place: place, into: &entries)
                }
                continue
            }
            guard values.isDirectory == true || linked,
                  let plain = place(URL(fileURLWithPath: url.path, isDirectory: true)),
                  let bundle = Bundle(url: plain), let id = bundle.bundleIdentifier, LinkPolicy.allows(id)
            else { continue }
            let info = bundle.infoDictionary ?? [:]
            guard !ResumePolicy.isBackground(info) else { continue }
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
        return distinct(listed + running.filter { known.insert($0.bundleID.lowercased()).inserted }).sorted(by: inOrder)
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

    /// The bundle chooses this text itself, so it is made into one plain line before anyone reads or shows it.
    static func name(of url: URL) -> String {
        let shown = FileManager.default.displayName(atPath: url.path)
        return clean(shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown)
    }

    static func clean(_ name: String) -> String {
        let text = AssistantText.line(name)
        return text.isEmpty ? "App utan namn" : text
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Two web apps from one site can show the same name. Entries that share a name are called by their file names
    /// instead, when those differ. The shared name still finds them. The order is kept.
    static func distinct(_ entries: [Entry]) -> [Entry] {
        var result = entries
        for indices in Dictionary(grouping: entries.indices, by: { fold(entries[$0].name) }).values
        where indices.count > 1 && Set(indices.map { fold(entries[$0].file) }).count == indices.count {
            for index in indices where entries[index].file != entries[index].name {
                result[index].shared = entries[index].shared ?? entries[index].name
                result[index].name = entries[index].file
            }
        }
        return result
    }

    /// Whether a search text is part of any of the app's names or of its identifier.
    static func mentions(_ query: String, _ entry: Entry) -> Bool {
        let wanted = fold(query)
        return [entry.name, entry.file, entry.bundleID, entry.shared].contains { $0.map(fold)?.contains(wanted) == true }
    }

    /// An identifier or the exact name that Reprise shows wins. Then the name that macOS shows or the file's name,
    /// and last a part of any of them, which must point to a single app.
    static func match(_ query: String, in entries: [Entry]) -> Match {
        let wanted = fold(query.hasSuffix(".app") ? String(query.dropLast(4)) : query)
        guard !wanted.isEmpty else { return .none }
        func names(_ entry: Entry) -> [String] {
            ([entry.name, entry.file] + (entry.shared.map { [$0] } ?? [])).map(fold)
        }
        if let entry = entries.first(where: { fold($0.bundleID) == wanted }) { return .found(entry) }
        let tests: [(Entry) -> Bool] = [
            { fold($0.name) == wanted },
            { names($0).contains(wanted) },
            // "Word" means Microsoft Word, not an app with "password" in its name.
            { names($0).contains { $0.split(separator: " ").contains(Substring(wanted)) } },
            { names($0).contains { $0.contains(wanted) } },
        ]
        for test in tests {
            let hits = entries.filter(test)
            if hits.count == 1 { return .found(hits[0]) }
            if hits.count > 1 { return .several(labels(hits)) }
        }
        return .none
    }

    /// Hits with the same name are told apart by their identifiers, which `match` also accepts.
    static func labels(_ hits: [Entry]) -> [String] {
        let counts = Dictionary(hits.map { (fold($0.name), 1) }, uniquingKeysWith: +)
        return hits.map { counts[fold($0.name)] == 1 ? $0.name : "\($0.name) (\($0.bundleID))" }
    }
}
