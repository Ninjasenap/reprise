import Foundation
import RepriseCore
import RepriseMac
import Testing

struct LocalDirectoryTests {
    @Test func combiningMarkCannotSkipWritableAncestor() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let folder = root.appendingPathComponent("\u{301}data", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let file = folder.appendingPathComponent("projects.json", isDirectory: false)
        let store = ProjectStore(directory: folder)
        let book = try ProjectBook(names: ["Studio"])

        try files.setAttributes([.posixPermissions: 0o770], ofItemAtPath: root.path)
        #expect(throws: ProjectBook.Failure.invalidLocation) { try book.save(to: file) }
        #expect(throws: ProjectBook.Failure.invalidLocation) { _ = try store.loadOrMigrate(names: ["Other"]) }
        #expect(try files.contentsOfDirectory(atPath: folder.path).isEmpty)

        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        try book.save(to: file)
        #expect(try ProjectBook.load(from: file) == book)
        #expect(try store.loadOrMigrate(names: ["Other"]).book == book)
        #expect(try store.reload().book == book)
    }
}
