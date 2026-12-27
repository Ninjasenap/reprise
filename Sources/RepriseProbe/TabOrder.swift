import Darwin
import Foundation

/// E1 evidence only. Accept one cleartext Chromium SNSS v3 snapshot of our six synthetic pages.
/// Format references in Chromium components/sessions/core include command_storage_backend.cc,
/// session_service_commands.cc, base_session_service_commands.cc and serialized_navigation_entry.cc.
enum TabOrder {
    static func confirmed(in root: URL, base: URL) -> Bool {
        guard let port = base.port, (1...65535).contains(port),
              let token = UUID(uuidString: base.lastPathComponent),
              base.absoluteString == "http://127.0.0.1:\(port)/\(token.uuidString.lowercased())/",
              let snapshot = readFixture(root) else { return false }
        let pages = ["A/1", "A/2", "A/3", "B/1", "B/2", "B/3"].map { Data((base.absoluteString + $0).utf8) }
        return (try? matches(snapshot, pages)) == true
    }

    private static func readFixture(_ root: URL) -> Data? {
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        guard let id = UUID(uuidString: String(root.lastPathComponent.suffix(36))),
              root.absoluteString == temporary.appendingPathComponent(
                "Reprise-Edge-" + id.uuidString, isDirectory: true).absoluteString else { return nil }

        // Foundation can abbreviate the system temporary directory through a symlink.
        guard let parent = realpath(temporary.path, nil) else { return nil }
        defer { free(parent) }
        let folder = String(cString: parent) + "/" + root.lastPathComponent + "/Default/Sessions"
        let fd = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        guard let directory = fdopendir(fd) else { close(fd); return nil }
        defer { closedir(directory) }
        var file: String?
        while true {
            errno = 0
            guard let entry = readdir(directory) else { break }
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if name.hasPrefix("Session_") {
                guard file == nil, name.wholeMatch(of: /Session_[0-9]+/) != nil else { return nil }
                file = name
            }
        }
        guard errno == 0, let file else { return nil }
        let handle = openat(fd, file, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard handle >= 0 else { return nil }
        defer { close(handle) }
        var info = stat()
        guard fstat(handle, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_nlink == 1, (8...2_097_152).contains(info.st_size) else { return nil }
        var data = Data(count: Int(info.st_size) + 1)
        guard data.withUnsafeMutableBytes({ read(handle, $0.baseAddress, $0.count) }) == info.st_size else { return nil }
        data.removeLast()
        return data
    }

    private enum Invalid: Error { case record }
    private struct Reader {
        var bytes: Data
        mutating func take(_ size: Int) throws -> Data {
            guard size <= bytes.count else { throw Invalid.record }
            defer { bytes = bytes.dropFirst(size) }
            return bytes.prefix(size)
        }
        mutating func number(_ width: Int = 4) throws -> Int {
            try take(width).reversed().reduce(0) { ($0 << 8) | Int($1) }
        }
        mutating func field(unit: Int = 1) throws -> Data {
            let count = try number() * unit
            return try take((count + 3) & ~3).prefix(count)
        }
    }

    private struct Tab {
        var window: Int?
        var index: Int?
        var page: Int?
    }

    private static func matches(_ data: Data, _ pages: [Data]) throws -> Bool {
        var stream = Reader(bytes: data)
        guard try stream.number() == 0x53534E53, try stream.number() == 3 else { return false }
        var tabs: [Int: Tab] = [:]
        var marker = false
        while !stream.bytes.isEmpty {
            let size = try stream.number(2)
            var record = try Reader(bytes: stream.take(size))
            let command = try record.number(1)
            let length = record.bytes.count
            switch command {
            case 131, 132:
                // Opaque Edge 159 records observed in fresh fixtures. Use only
                // the standard window, tab-index and navigation records as evidence.
                guard length == (command == 131 ? 12 : 8) else { return false }
            case 255:
                guard !marker, length == 0 else { return false }
                marker = true
            case 0, 2, 7:
                guard length == 8 else { return false }
                let first = try record.number(), second = try record.number()
                if command == 0 { tabs[second, default: Tab()].window = first }
                if command == 2 { tabs[first, default: Tab()].index = second }
                if command == 7, second != 0 { return false }
            case 6:
                guard try record.number() == length - 4, length.isMultiple(of: 4) else { return false }
                let id = try record.number()
                guard try record.number() == 0, let page = try pages.firstIndex(of: record.field()) else { return false }
                _ = try record.field(unit: 2) // Skip title and state without decoding either.
                _ = try record.field()
                _ = try record.number() // Transition type ends the required navigation fields.
                tabs[id, default: Tab()].page = page
            case 8, 9, 12, 14, 20, 21, 25, 32, 34, 36:
                let sizes = [8: 8, 9: 8, 12: 8, 14: 24, 20: 4, 21: 16, 25: 32, 32: 8, 34: 8, 36: 32]
                guard sizes[command] == length else { return false }
            case 13, 15, 19, 23, 27...31, 33, 35, 37:
                guard length >= 8, length.isMultiple(of: 4), try record.number() == length - 4 else { return false }
            default: return false // Includes closures, history pruning and unknown commands.
            }
            guard tabs.count <= 6 else { return false }
        }
        guard marker, tabs.count == 6 else { return false }
        var windows: [Int: Int] = [:]
        var seen = Set<Int>()
        for (id, tab) in tabs {
            guard id > 0, let window = tab.window, window > 0, let page = tab.page,
                  seen.insert(page).inserted, tab.index == page % 3,
                  windows[page / 3, default: window] == window else { return false }
            windows[page / 3] = window
        }
        return Set(windows.values).count == 2
    }
}
