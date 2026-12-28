import Darwin
import Foundation
@testable import RepriseMac
import Testing

@MainActor
struct CreatedWordTests {
    private func fixture(_ test: @MainActor (URL, URL) async throws -> Void) async throws {
        let manager = FileManager.default
        // The conventional /var alias is a symlink. Exercise the physical directory.
        let path = manager.temporaryDirectory.path
        let temp = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path, isDirectory: true)
        let root = temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: root) }
        try await test(root, root.appendingPathComponent("Synthetic.docx", isDirectory: false))
    }

    @Test func renamedFileIsRefusedUntilItReturns() async throws {
        try await fixture { root, url in
            let created = try WordDocument.createBlank(at: url)
            try created.validate()
            let moved = root.appendingPathComponent("Moved.docx", isDirectory: false)
            try FileManager.default.moveItem(at: url, to: moved)
            #expect(throws: WordDocument.Failure.file) { try created.validate() }
            try FileManager.default.moveItem(at: moved, to: url)
            try created.validate()
        }
    }

    @Test func replacementIsNeverAccepted() async throws {
        try await fixture { _, url in
            let created = try WordDocument.createBlank(at: url)
            try FileManager.default.removeItem(at: url)
            try Data("stand-in".utf8).write(to: url)
            // The replacement is a valid file on its own, but it is not the created one.
            _ = try WordDocument.LocalFile(url)
            #expect(throws: WordDocument.Failure.changed) { try created.validate() }
        }
    }

    @Test func symbolicLinkToTheCreatedFileIsRefused() async throws {
        try await fixture { root, url in
            let created = try WordDocument.createBlank(at: url)
            let moved = root.appendingPathComponent("Moved.docx", isDirectory: false)
            try FileManager.default.moveItem(at: url, to: moved)
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: moved)
            #expect(throws: WordDocument.Failure.file) { try created.validate() }
        }
    }

    @Test func hardLinkIsRefusedUntilRemoved() async throws {
        try await fixture { root, url in
            let created = try WordDocument.createBlank(at: url)
            let link = root.appendingPathComponent("Link.docx", isDirectory: false)
            try FileManager.default.linkItem(at: url, to: link)
            #expect(throws: WordDocument.Failure.file) { try created.validate() }
            try FileManager.default.removeItem(at: link)
            try created.validate()
        }
    }

    @Test func replacementDuringLookupRefusesTheSyntheticHandle() async throws {
        try await fixture { _, url in
            let created = try WordDocument.createBlank(at: url)
            do {
                let _: Int = try await WordDocument.resolve(validate: { try created.validate() }, lookup: {
                    try Data("stand-in".utf8).write(to: url, options: .atomic)
                    return 1
                }, request: { Issue.record("Unexpected open request") })
                Issue.record("Accepted a window for a replaced file")
            } catch WordDocument.Failure.changed {}
        }
    }

    @Test func validationLeavesTheSyntheticAccessTimeAlone() async throws {
        try await fixture { _, url in
            let created = try WordDocument.createBlank(at: url)
            // Metadata access still requires permission to inspect the file.
            let past = timeval(tv_sec: 1_000_000_000, tv_usec: 0)
            try #require(utimes(url.path, [past, past]) == 0)
            try created.validate()
            var info = stat()
            try #require(lstat(url.path, &info) == 0)
            #expect(info.st_atimespec.tv_sec == past.tv_sec)
        }
    }

    @Test func descriptionsAndReflectionHideTheLocation() async throws {
        try await fixture { root, url in
            let created = try WordDocument.createBlank(at: url)
            var text = String(describing: created) + String(reflecting: created)
            dump(created, to: &text)
            #expect(!text.contains(root.lastPathComponent))
            #expect(!text.contains(url.lastPathComponent))
        }
    }
}
