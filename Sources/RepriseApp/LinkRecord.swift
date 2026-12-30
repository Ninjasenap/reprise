import AppKit
import Darwin
import RepriseMac

/// Which windows are linked, and to which workspaces and zones. A start gives the same windows the same links, for as
/// long as their apps have kept running, however long ago Reprise quit. Each window is named by its process number,
/// the start of that process and the window's number, so an entry can only ever fit the very window it was written
/// for. Holds workspaces by identifier and zones as the saved links do, with the name of the zone's layout. Never an
/// app, an app's name or a window's title.
///
/// Written again when the links change, after every switch and at quit. Reading leaves the file in place, since a
/// start that ends early must not lose it.
///
/// A run that quits writes its note first and this record after it. A note that is newer than the record therefore
/// comes from a run that did not keep the record, such as an earlier build that has been used in between. The record
/// then says nothing about what that run linked and unlinked, and is removed unread.
struct LinkRecord {
    static let name = "linked-windows.json"
    static let limit = 262_144
    /// More windows than anyone links. A longer list is not written and not read.
    static let most = 512

    private struct Content: Codable {
        let version: Int
        let written: Double
        let links: [NotedLink]
    }

    let directory: URL
    private var path: String { directory.appendingPathComponent(Self.name).path }
    private var draft: String { path + ".new" }

    /// Replaces the record in one step. Without links, or if anything fails, there is no record afterwards: an old
    /// one would give windows links that they no longer have. False if the links were not written.
    @discardableResult
    func write(_ links: [NotedLink], now: Date = Date()) -> Bool {
        if links.isEmpty { return remove() }
        guard save(links, now: now) else {
            remove()
            return false
        }
        return true
    }

    private func save(_ links: [NotedLink], now: Date) -> Bool {
        guard Self.remove(draft), links.count <= Self.most,
              let data = try? JSONEncoder().encode(Content(version: 1, written: now.timeIntervalSinceReferenceDate,
                                                          links: links)), data.count <= Self.limit
        else { return false }
        let fd = open(draft, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        let written = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        close(fd)
        guard written == data.count, rename(draft, path) == 0 else {
            _ = Self.remove(draft)
            return false
        }
        return true
    }

    /// Nothing for a record that is missing, damaged, too large, not private or not the user's own. `note` is when
    /// the note of the last quit was written, if there is one. A record from before that is removed.
    func read(note: Double? = nil) -> [NotedLink] {
        guard let content = content() else { return [] }
        if let note, note > content.written {
            remove()
            return []
        }
        return content.links
    }

    private func content() -> Content? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o077 == 0, info.st_size > 0, info.st_size <= Self.limit else { return nil }
        var data = Data(count: Int(info.st_size))
        let count = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        guard count == data.count, let content = try? JSONDecoder().decode(Content.self, from: data),
              content.version == 1, content.links.count <= Self.most else { return nil }
        return content
    }

    @discardableResult
    func remove() -> Bool { Self.remove(path) }

    private static func remove(_ path: String) -> Bool { unlink(path) == 0 || errno == ENOENT }

    /// What a start works from. The note from a quit a moment ago is the newer of the two, so it decides for the
    /// windows that it names. Entries of processes that have ended are of no use.
    static func merged(note: [NotedLink], record: [NotedLink], lives: (HiddenWindow) -> Bool) -> [NotedLink] {
        let noted = Set(note.map(\.window))
        return (note + record.filter { !noted.contains($0.window) }).filter { lives($0.window) }
    }

    /// What is written: the links as they are now, and those from before the start that still wait for their
    /// window. Each window is listed once, with the first links given for it, so never with older ones as well.
    static func current(_ live: [NotedLink], waiting: [NotedLink]) -> [NotedLink] {
        var seen: Set<HiddenWindow> = []
        return (live + waiting).filter { seen.insert($0.window).inserted }
            .sorted { ($0.window.pid, $0.window.number) < ($1.window.pid, $1.window.number) }
    }
}

extension AppDelegate {
    /// Long enough for a switch to finish and for a newly linked window to come to rest.
    static var recordDelay: Duration { .seconds(2) }

    /// A frame that is read during a drag fits no window.
    var recordState: RestoreSchedule.State {
        guard desktop != nil else { return .drop }
        return NSEvent.pressedMouseButtons & 1 != 0 ? .wait : .ready
    }

    /// Asks an app only when a link has changed or a switch has brought other windows into view, never for a mere
    /// change of focus. Writes only what differs from the record on disk.
    func writeLinkRecord() {
        recordPending = false
        let state = desktop.linkState
        let looking = recordLooks || state != recordedState
        recordLooks = false
        recordedState = state
        // Links from before the start are kept while their windows are still looked for.
        let links = LinkRecord.current(desktop.recordedLinks(looking: looking), waiting: notedLinks?.links ?? [])
        guard links != recorded else { return }
        recorded = LinkRecord(directory: directory).write(links) ? links : nil
    }
}
