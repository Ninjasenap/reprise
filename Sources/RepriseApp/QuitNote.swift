import AppKit
import Darwin
import RepriseMac

/// Which windows were hidden when Reprise quit. Quitting shows them all, and a start soon afterwards puts the same
/// ones away again. Holds process numbers, start times and window numbers only. Read once, then gone.
struct QuitNote {
    static let name = "hidden-windows.json"
    /// Long enough for an update or a restart of Reprise.
    static let lifetime = 300.0
    private static let limit = 65_536

    private struct Content: Codable {
        let version: Int
        let written: Double
        let windows: [HiddenWindow]
    }

    let directory: URL
    private var path: String { directory.appendingPathComponent(Self.name).path }

    /// Replaces any earlier note. Without windows there is none.
    func write(_ windows: [HiddenWindow], now: Date = Date()) {
        guard Self.remove(path), !windows.isEmpty,
              let data = try? JSONEncoder().encode(Content(version: 1, written: now.timeIntervalSinceReferenceDate,
                                                          windows: windows)),
              data.count <= Self.limit else { return }
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let written = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        if written != data.count { _ = Self.remove(path) }
    }

    /// Always deletes the note. One that cannot be deleted, is too old or is damaged gives nothing.
    func take(now: Date = Date()) -> [HiddenWindow] {
        let data = read()
        guard Self.remove(path), let data, let content = try? JSONDecoder().decode(Content.self, from: data),
              content.version == 1 else { return [] }
        let age = now.timeIntervalSinceReferenceDate - content.written
        return (0...Self.lifetime).contains(age) ? content.windows : []
    }

    private func read() -> Data? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o077 == 0, info.st_size > 0, info.st_size <= Self.limit else { return nil }
        var data = Data(count: Int(info.st_size))
        let count = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        return count == data.count ? data : nil
    }

    private static func remove(_ path: String) -> Bool { unlink(path) == 0 || errno == ENOENT }
}

/// The note while Reprise starts. Anything the user does meanwhile takes precedence.
struct Leftovers {
    let windows: [HiddenWindow]
    let visit: UUID
    private let until: ContinuousClock.Instant
    /// The app in front, until Reprise has seen another one.
    private var last: pid_t?
    private var visited: Set<pid_t> = []

    init(_ windows: [HiddenWindow], visit: UUID, front: pid_t?, now: ContinuousClock.Instant = .now) {
        self.windows = windows
        self.visit = visit
        last = front
        until = now + .seconds(QuitNote.lifetime)
    }

    /// Returning to the app that was in front all along is no choice.
    mutating func activated(_ pid: pid_t) {
        if pid != last { visited.insert(pid) }
        last = pid
    }

    /// Another window came forward within the app.
    mutating func focusChanged(in pid: pid_t) { visited.insert(pid) }

    /// Which windows may still be put away. An app that the user has turned to keeps all of its windows in view.
    func remaining(visit: UUID, now: ContinuousClock.Instant = .now) -> [HiddenWindow] {
        guard visit == self.visit, now < until else { return [] }
        return windows.filter { !visited.contains($0.pid) }
    }
}

extension AppDelegate {
    /// Call once the saved links have been restored, while Reprise is idle.
    func hideLeftovers() {
        guard let left = leftovers else { return }
        leftovers = nil
        let remaining = left.remaining(visit: desktop.visit)
        guard !remaining.isEmpty, desktop.linksAutomatically, ManagedWindow.trusted,
              NSEvent.pressedMouseButtons == 0 else { return }
        var windows = ManagedWindow.find(remaining)
        if let app = NSWorkspace.shared.frontmostApplication, windows.contains(where: { $0.belongs(to: app) }) {
            // The window in front is in use. If it cannot be told, leave the whole app.
            let focused = try? ManagedWindow.focused(in: app)
            windows.removeAll { window in window.belongs(to: app) && focused.map { $0.same(as: window) } ?? true }
        }
        guard !windows.isEmpty else { return }
        quietFocus()
        desktop.hideAgain(windows)
        quietFocus()
    }
}
