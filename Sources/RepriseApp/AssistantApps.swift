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

        var appKey: AppKey { AppKey.forBundle(bundleID: bundleID, url: url) }
        var location: String { appKey.location }

        /// The name of the bundle file. Two apps in one folder never share it.
        var file: String { AssistantText.line(url.deletingPathExtension().lastPathComponent) }
    }

    enum Match: Equatable {
        case found(Entry)
        case none
        /// Names to ask about. Those that are alike carry their identifiers or locations.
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

    /// List each copy once, even when two paths lead to the same bundle. `place` gives the bundle to list
    /// for a path, or nil if no link may be saved for an app there.
    static func installed(from sources: [Source], place: (URL) -> URL?) -> [Entry] {
        var entries: [AppKey: Entry] = [:]
        for source in sources {
            let folder = URL(fileURLWithPath: source.folder, isDirectory: true)
            collect(folder, names: source.names, depth: 0, place: place, into: &entries)
        }
        return distinct(Array(entries.values)).sorted(by: inOrder)
    }

    private static func inOrder(_ first: Entry, _ second: Entry) -> Bool {
        let order = first.name.localizedStandardCompare(second.name)
        return order == .orderedSame ? first.appKey < second.appKey : order == .orderedAscending
    }

    /// A link to a folder is skipped. A link to an app is listed only where `place` follows it, which the policy
    /// does for `/Applications/Safari.app` alone. The entry then names the real bundle.
    private static func collect(_ folder: URL, names: [String]?, depth: Int, place: (URL) -> URL?,
                                into entries: inout [AppKey: Entry]) {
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
            let key = AppKey.forBundle(bundleID: id, url: plain)
            if entries[key] == nil {
                entries[key] = Entry(name: name(of: plain), bundleID: id, url: plain,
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
    static func available(_ installed: [Entry], running: [Entry], saved: Set<AppKey>) -> [Entry] {
        let active = Set(running.map(\.appKey))
        var known = Set(installed.map(\.appKey))
        let counts = Dictionary(installed.map { ($0.bundleID.lowercased(), 1) }, uniquingKeysWith: +)
        let exactIDs = Set(saved.filter { !$0.isLegacy }.map { $0.bundleID.lowercased() })
        let listed = installed.filter { entry in
            guard entry.menuBar else { return true }
            let key = entry.appKey, id = key.bundleID.lowercased()
            return active.contains(key) || saved.contains(key)
                || (counts[id] == 1 && !exactIDs.contains(id) && saved.contains(.legacy(key.bundleID)))
        }
        return distinct(listed + running.filter { known.insert($0.appKey).inserted }).sorted(by: inOrder)
    }

    /// The entry of an app that is already linked. Two installed copies must not hide its name.
    @MainActor
    static func entry(of key: AppKey) -> Entry {
        let bundleID = key.bundleID
        if !key.isLegacy {
            let path = LinkPolicy.expandLocation(key.location)
                ?? URL(fileURLWithPath: key.location, isDirectory: true)
            let url = LinkPolicy.resolved(path) ?? path
            return Entry(name: name(of: url), bundleID: bundleID, url: url)
        }
        let url = ResumeRunner.location(of: bundleID) ?? LinkedCopies.running(key: key).first?.bundleURL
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

    /// Search names, identifiers and locations.
    static func mentions(_ query: String, _ entry: Entry) -> Bool {
        let wanted = fold(query)
        return [entry.name, entry.file, entry.bundleID, entry.shared, entry.location].contains {
            $0.map(fold)?.contains(wanted) == true
        }
    }

    /// Prefer the full location, then the identifier, then names and parts of names.
    static func match(_ query: String, in entries: [Entry]) -> Match {
        let pathQuery = query.lowercased()
        if pathQuery.hasPrefix("/") || pathQuery.hasPrefix("~/") {
            let hits = entries.filter { $0.location.lowercased() == pathQuery }
            if hits.count == 1 { return .found(hits[0]) }
            if hits.count > 1 { return .several(labels(hits)) }
        }
        let exact = fold(query)
        let wanted = exact.hasSuffix(".app") ? String(exact.dropLast(4)) : exact
        guard !wanted.isEmpty else { return .none }
        func names(_ entry: Entry) -> [String] {
            ([entry.name, entry.file] + (entry.shared.map { [$0] } ?? [])).map(fold)
        }
        let tests: [(Entry) -> Bool] = [
            { exact != wanted && fold($0.bundleID) == exact },
            { fold($0.bundleID) == wanted },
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

    /// Use locations when even the identifier cannot tell two names apart.
    static func labels(_ hits: [Entry]) -> [String] {
        let counts = Dictionary(hits.map { (fold($0.name), 1) }, uniquingKeysWith: +)
        let copies = Dictionary(hits.map { ([fold($0.name), fold($0.bundleID)], 1) }, uniquingKeysWith: +)
        return hits.map { entry in
            let name = fold(entry.name)
            guard counts[name] != 1 else { return entry.name }
            let unique = copies[[name, fold(entry.bundleID)]] == 1
            return "\(entry.name) (\(unique ? entry.bundleID : entry.location))"
        }
    }
}
