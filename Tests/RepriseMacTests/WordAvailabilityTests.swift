import Darwin
import Foundation
@testable import RepriseMac
import Testing

// This suite stays off the main actor to exercise the nonisolated API.
struct WordAvailabilityTests {
    private func fixture(_ test: (URL, URL) throws -> Void) throws {
        let manager = FileManager.default
        // The conventional /var alias is a symlink. Exercise the physical directory.
        let path = manager.temporaryDirectory.path
        let temp = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path, isDirectory: true)
        let root = temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: root) }
        try test(root, root.appendingPathComponent("Synthetic.docx", isDirectory: false))
    }

    @Test func regularFileIsReadyAndUnchanged() throws {
        try fixture { _, url in
            try Data("fixture".utf8).write(to: url)
            let past = timeval(tv_sec: 1_000_000_000, tv_usec: 0)
            try #require(utimes(url.path, [past, past]) == 0)
            #expect(WordDocument.availability(of: url) == .ready)
            var info = stat()
            try #require(lstat(url.path, &info) == 0)
            #expect(info.st_atimespec.tv_sec == past.tv_sec)
            #expect(info.st_mtimespec.tv_sec == past.tv_sec)
        }
    }

    @Test func absentLeafIsMissingAndNotCreated() throws {
        try fixture { root, url in
            #expect(WordDocument.availability(of: url) == .missing)
            let entries = try FileManager.default.contentsOfDirectory(atPath: root.path)
            #expect(entries.isEmpty)
        }
    }

    @Test func absentOrNonDirectoryParentIsUncertain() throws {
        try fixture { root, url in
            let parent = root.appendingPathComponent("Parent", isDirectory: true)
            let child = parent.appendingPathComponent(url.lastPathComponent, isDirectory: false)
            #expect(WordDocument.availability(of: child) == .uncertain)
            try Data().write(to: URL(fileURLWithPath: parent.path, isDirectory: false))
            #expect(WordDocument.availability(of: child) == .uncertain)
        }
    }

    @Test func sharedParentDoesNotDisqualifyAnExistingFile() throws {
        try fixture { root, url in
            try #require(chmod(root.path, 0o770) == 0)
            #expect(WordDocument.availability(of: url) == .uncertain)
            try Data().write(to: url)
            #expect(WordDocument.availability(of: url) == .ready)
        }
    }

    @Test func symbolicLinksAreUncertain() throws {
        try fixture { root, url in
            let manager = FileManager.default
            let target = root.appendingPathComponent("Target.docx", isDirectory: false)
            try manager.createSymbolicLink(at: url, withDestinationURL: target)
            #expect(WordDocument.availability(of: url) == .uncertain)
            try Data("fixture".utf8).write(to: target)
            #expect(WordDocument.availability(of: url) == .uncertain)
        }
    }

    @Test func symlinkedParentIsUncertain() throws {
        try fixture { root, url in
            let manager = FileManager.default
            let folder = root.appendingPathComponent("Folder", isDirectory: true)
            let alias = root.appendingPathComponent("Alias", isDirectory: true)
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            try manager.createSymbolicLink(atPath: alias.path, withDestinationPath: folder.path)
            let child = alias.appendingPathComponent(url.lastPathComponent, isDirectory: false)
            #expect(WordDocument.availability(of: child) == .uncertain)
            try Data().write(to: folder.appendingPathComponent(url.lastPathComponent, isDirectory: false))
            #expect(WordDocument.availability(of: child) == .uncertain)
        }
    }

    @Test func hardLinkIsUncertain() throws {
        try fixture { root, url in
            try Data("fixture".utf8).write(to: url)
            let other = root.appendingPathComponent("Other.docx", isDirectory: false)
            try FileManager.default.linkItem(at: url, to: other)
            #expect(WordDocument.availability(of: url) == .uncertain)
        }
    }

    @Test func nonRegularEntriesAreUncertain() throws {
        try fixture { root, url in
            try #require(mkfifo(url.path, 0o600) == 0)
            #expect(WordDocument.availability(of: url) == .uncertain)
            let folder = root.appendingPathComponent("Folder.docx", isDirectory: false)
            try FileManager.default.createDirectory(atPath: folder.path, withIntermediateDirectories: false)
            #expect(WordDocument.availability(of: folder) == .uncertain)
        }
    }

    @Test func invalidURLsAreUncertain() throws {
        try fixture { root, _ in
            let remote = try #require(URL(string: "https://example.invalid/Synthetic.docx"))
            let hosted = try #require(URL(string: "file://example.invalid/Synthetic.docx"))
            let unsupported = root.appendingPathComponent("Synthetic.txt", isDirectory: false)
            for url in [remote, hosted, unsupported, root] {
                #expect(WordDocument.availability(of: url) == .uncertain)
            }
        }
    }
}
