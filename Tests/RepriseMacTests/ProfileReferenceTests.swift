import Foundation
@testable import RepriseMac
import SQLite3
import Testing

/// Synthetic names and temporary directories only. No browser or real profile is consulted.
struct ProfileReferenceTests {
    private let files = FileManager.default

    private func withFolder(_ test: (URL) throws -> Void) throws {
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        try test(root)
    }

    private func database(_ root: URL) -> URL {
        root.appendingPathComponent(ProfileStore.folderName).appendingPathComponent(ProfileStore.databaseName)
    }

    private func execute(_ file: URL, _ sql: String) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
    }

    @Test(arguments: ["Default", "Profile 1", "Profile 12", "Profile 9999"])
    func acceptsExactDirectoryAndFixedArguments(_ name: String) throws {
        let directory = try #require(ProfileDirectory(name))
        #expect(ProfileLauncher.arguments(for: directory) == ["--profile-directory=" + name, "--new-window"])
    }

    @Test(arguments: ["", "default", " Default", "Default ", "Default\n", "Profile", "Profile ", "Profile 0",
                      "Profile 01", "Profile 10000", "Profile -1", "Profile  1", "Profile 1 --app=x", "Profile １",
                      "Profile 1/..", "../Default", "Guest Profile", "System Profile", "Default\0", "https://example.test"])
    func rejectsEverythingElse(_ name: String) {
        #expect(ProfileDirectory(name) == nil)
    }

    @Test(arguments: ["", " Arbete", "Arbete ", "A\nB", "A\u{202e}B", "A\u{200b}B", "A\0B", String(repeating: "a", count: 41)])
    func rejectsUnsafeLabels(_ label: String) {
        var book = ProfileBook()
        #expect(throws: ProfileBook.Failure.label) { try book.add(label: label, directory: "Default") }
        #expect(book == ProfileBook())
    }

    @Test func profileIsSharedAndReopeningIsPerWorkspace() throws {
        var book = ProfileBook()
        let first = UUID(), second = UUID()
        let work = try book.add(label: "Arbete", directory: "Profile 2")
        let other = try book.add(label: "Privat", directory: "Default")
        #expect(throws: ProfileBook.Failure.label) { try book.add(label: "ARBETE", directory: "Profile 3") }
        #expect(throws: ProfileBook.Failure.duplicate) { try book.add(label: "Kopia", directory: "Profile 2") }
        try book.link(first, to: work.id)
        try book.link(second, to: work.id)
        #expect(book.linkCount(work.id) == 2 && !book.reopens(first))
        try book.setReopen(true, for: first)
        try book.link(first, to: work.id)
        #expect(book.reopens(first) && !book.reopens(second))
        try book.link(first, to: other.id)
        #expect(!book.reopens(first))
        try book.remove(work.id)
        #expect(book.profile(for: second) == nil && book.profile(for: first) == other)
    }

    @Test func readingCreatesNothingAndSavingIsPrivate() throws {
        try withFolder { root in
            let store = ProfileStore(directory: root)
            #expect(try store.load() == ProfileBook())
            #expect(try files.contentsOfDirectory(atPath: root.path).isEmpty)

            var book = ProfileBook()
            let workspace = UUID(), another = UUID()
            let profile = try book.add(label: "Ärenden 'A'; 案", directory: "Profile 7")
            try book.add(label: "Bas", directory: "Default")
            try book.link(workspace, to: profile.id)
            try book.link(another, to: profile.id)
            try book.setReopen(true, for: workspace)
            try store.save(book, expected: ProfileBook())
            #expect(try ProfileStore(directory: root).load() == book)

            let file = database(root)
            for (path, mode) in [(file.path, 0o600), (file.deletingLastPathComponent().path, 0o700)] {
                let value = try files.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber
                #expect(value?.intValue == mode)
            }
        }
    }

    @Test func staleWriterCannotOverwriteANewerValue() throws {
        try withFolder { root in
            let store = ProfileStore(directory: root)
            var newer = ProfileBook()
            try newer.add(label: "Arbete", directory: "Default")
            try store.save(newer, expected: ProfileBook())
            #expect(throws: ProfileStore.Failure.changed) {
                try store.save(ProfileBook(), expected: ProfileBook())
            }
            #expect(try store.load() == newer)
        }
    }

    @Test func rejectsTamperedValuesAndSchema() throws {
        for sql in ["UPDATE profiles SET directory = 'Default --app=x'", "UPDATE profiles SET label = ' '",
                    "UPDATE profiles SET id = 'x'", "PRAGMA user_version = 2", "CREATE TABLE extra (value TEXT)"] {
            try withFolder { root in
                let store = ProfileStore(directory: root)
                var book = ProfileBook()
                try book.add(label: "Arbete", directory: "Default")
                try store.save(book, expected: ProfileBook())
                try execute(database(root), sql)
                #expect(throws: ProfileStore.Failure.unsafe) { try store.load() }
                #expect(throws: ProfileStore.Failure.unsafe) { try store.save(ProfileBook(), expected: book) }
            }
        }
    }

    @Test func rejectsSharedPermissionsAndSymlinks() throws {
        try withFolder { root in
            let store = ProfileStore(directory: root)
            try store.save(ProfileBook(), expected: ProfileBook())
            let file = database(root)
            try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            #expect(throws: ProfileStore.Failure.unsafe) { try store.load() }
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            #expect(try store.load() == ProfileBook())

            let target = root.appendingPathComponent("target.sqlite")
            try files.moveItem(at: file, to: target)
            try files.createSymbolicLink(at: file, withDestinationURL: target)
            #expect(throws: ProfileStore.Failure.unsafe) { try store.load() }
        }
    }
}

@MainActor
struct ProfileLauncherTests {
    @MainActor
    private final class Edge {
        var running = false
        var current = true
        var opened: [[String]] = []
        var verified = 0
        var duringVerification: () throws -> Void = {}
        var requireDirectory: (ProfileDirectory) throws -> Void = { _ in }

        var launcher: ProfileLauncher {
            ProfileLauncher(
                isRunning: { self.running },
                verify: { self.verified += 1; try self.duringVerification() },
                requireDirectory: { try self.requireDirectory($0) },
                open: { self.opened.append($0); self.running = true }
            )
        }
    }

    private let directory = ProfileDirectory("Profile 2")!

    @Test func automaticLaunchOpensOnceAndExplicitLaunchOpensAgain() async throws {
        let edge = Edge()
        #expect(try await edge.launcher.launch(directory, mode: .onlyIfAbsent) { true } == .requested)
        #expect(try await edge.launcher.launch(directory, mode: .onlyIfAbsent) { true } == .alreadyRunning)
        #expect(edge.opened.count == 1 && edge.verified == 1)
        #expect(try await edge.launcher.launch(directory, mode: .explicit) { true } == .requested)
        let arguments = ["--profile-directory=Profile 2", "--new-window"]
        #expect(edge.opened == [arguments, arguments])
    }

    /// A physical temporary path, since the check refuses the system /var alias.
    private func withRoot(_ test: @MainActor (URL) async throws -> Void) async throws {
        let files = FileManager.default
        let path = files.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let root = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        try await test(root)
    }

    @Test func missingDirectoryNeverOpensAndIsNotCreated() async throws {
        try await withRoot { root in
            let edge = Edge()
            edge.requireDirectory = { try ProfileLauncher.requireExisting($0, in: root) }
            for mode in [ProfileLauncher.Mode.explicit, .onlyIfAbsent] {
                await #expect(throws: ProfileLauncher.Failure.directory) {
                    _ = try await edge.launcher.launch(directory, mode: mode) { true }
                }
            }
            #expect(edge.opened.isEmpty)
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)

            // Removal during verification is caught because the check runs last.
            let folder = root.appendingPathComponent(directory.name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            edge.duringVerification = { try FileManager.default.removeItem(at: folder) }
            await #expect(throws: ProfileLauncher.Failure.directory) {
                _ = try await edge.launcher.launch(directory, mode: .explicit) { true }
            }
            #expect(edge.opened.isEmpty)

            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            edge.duringVerification = {}
            #expect(try await edge.launcher.launch(directory, mode: .explicit) { true } == .requested)
            #expect(edge.opened.count == 1)
        }
    }

    @Test func directoryCheckRejectsFilesSymlinksAndOtherCase() async throws {
        try await withRoot { root in
            let files = FileManager.default
            let folder = root.appendingPathComponent(directory.name)
            @MainActor func rejects(in parent: URL) {
                #expect(throws: ProfileLauncher.Failure.directory) {
                    try ProfileLauncher.requireExisting(directory, in: parent)
                }
            }

            try Data().write(to: folder)
            rejects(in: root)
            try files.removeItem(at: folder)

            let target = root.appendingPathComponent("target", isDirectory: true)
            try files.createDirectory(at: target.appendingPathComponent(directory.name), withIntermediateDirectories: true)
            try ProfileLauncher.requireExisting(directory, in: target)
            try files.createSymbolicLink(at: folder, withDestinationURL: target)
            rejects(in: root)
            try files.removeItem(at: folder)

            let alias = root.appendingPathComponent("alias")
            try files.createSymbolicLink(at: alias, withDestinationURL: target)
            rejects(in: alias)

            // Refused on both case-insensitive and case-sensitive volumes.
            try files.createDirectory(at: root.appendingPathComponent("profile 2"), withIntermediateDirectories: false)
            rejects(in: root)
        }
    }

    @Test func edgeStartedDuringVerificationPreventsReopening() async throws {
        let edge = Edge()
        edge.duringVerification = { edge.running = true }
        #expect(try await edge.launcher.launch(directory, mode: .onlyIfAbsent) { true } == .alreadyRunning)
        #expect(edge.opened.isEmpty)
    }

    @Test func staleWorkspaceOrFailedVerificationNeverOpens() async {
        let edge = Edge()
        edge.duringVerification = { edge.current = false }
        await #expect(throws: ProfileLauncher.Failure.stale) {
            _ = try await edge.launcher.launch(directory, mode: .explicit) { edge.current }
        }
        edge.duringVerification = { throw ProfileLauncher.Failure.identity }
        await #expect(throws: ProfileLauncher.Failure.identity) {
            _ = try await edge.launcher.launch(directory, mode: .explicit) { true }
        }
        #expect(edge.opened.isEmpty)
    }
}
