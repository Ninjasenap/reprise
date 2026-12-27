import Darwin
import Foundation
import RepriseCore
import Testing

struct ProjectBookTests {
    private typealias Failure = ProjectBook.Failure

    @Test func stableOrderAndSelection() throws {
        var book = try ProjectBook(names: [" First ", "Second"])
        let first = book.active
        let second = book.projects[1].id
        let third = try book.create("Third")
        #expect(book.active == first)
        #expect(book.projects[0].name == "First")
        try book.select(second)
        try book.rename(second, to: " Revised ")
        try book.setLayout(.halves, for: second)
        #expect(book.projects.map(\.id) == [first, second, third])
        #expect(book.projects.map(\.layout) == [.focus, .halves, .focus])
        #expect(book.projects[1].name == "Revised")
        #expect(book.active == second)
        let survivor = book.projects[2]
        try book.remove(first)
        #expect(book.active == second)
        try book.remove(second)
        #expect(book.active == third)
        #expect(book.projects == [survivor])
        _ = try book.create("Fourth")
        #expect(book.projects[0] == survivor)
    }

    @Test func failedChangesAreAtomic() throws {
        var book = try ProjectBook(names: ["First"])
        let original = book
        let unknown = UUID()
        #expect(throws: Failure.empty) { try book.remove(original.active) }
        #expect(throws: Failure.duplicateName) { _ = try book.create(" FIRST ") }
        #expect(throws: Failure.invalidName) { try book.rename(original.active, to: "   ") }
        #expect(throws: Failure.unknownProject) { try book.remove(unknown) }
        #expect(throws: Failure.unknownProject) { try book.rename(unknown, to: "Another") }
        #expect(throws: Failure.unknownProject) { try book.select(unknown) }
        #expect(throws: Failure.unknownProject) { try book.setLayout(.thirds, for: unknown) }
        #expect(book == original)
    }

    @Test func validateBoundaries() throws {
        #expect(throws: Failure.empty) { _ = try ProjectBook(names: []) }
        #expect(throws: Failure.invalidName) { _ = try ProjectBook(names: ["A\nB"]) }
        #expect(throws: Failure.duplicateName) { _ = try ProjectBook(names: ["Café", "CAFE\u{301}"]) }
        let names = (1...12).map { "Project \($0)" }
        var book = try ProjectBook(names: names)
        #expect(Set(book.projects.map(\.symbol)).count == 12)
        #expect(throws: Failure.full) { _ = try book.create("Overflow") }
        #expect(throws: Failure.full) { _ = try ProjectBook(names: names + ["Overflow"]) }
        #expect(book.projects.map(\.name) == names)
    }

    @Test func namesFitFortyUserPerceivedCharactersAfterTrimming() throws {
        let boundary = String(repeating: "e\u{301}", count: 40)
        let tooLong = boundary + "X"
        var book = try ProjectBook(names: ["  \(boundary)  "])
        let id = book.active
        #expect(book.projects[0].name == boundary)
        #expect(throws: Failure.invalidName) { _ = try ProjectBook(names: [tooLong]) }
        #expect(throws: Failure.invalidName) { _ = try book.create(tooLong) }
        #expect(throws: Failure.invalidName) { try book.rename(id, to: tooLong) }
        #expect(book.projects.map(\.name) == [boundary])
    }

    @Test func directDecodingEnforcesInvariants() throws {
        struct Row: Encodable {
            var id = UUID()
            var name: String
            var symbol: String
            var layout = ZoneLayout.focus
        }
        struct Fixture: Encodable {
            let projects: [Row]
            let active: UUID
        }
        let a = Row(name: "Alpha", symbol: "folder.fill")
        func decode(_ projects: [Row], active: UUID? = nil) throws {
            let data = try JSONEncoder().encode(Fixture(projects: projects, active: active ?? a.id))
            _ = try JSONDecoder().decode(ProjectBook.self, from: data)
        }
        try decode([a])
        #expect(throws: Failure.empty) { try decode([]) }
        #expect(throws: Failure.full) { try decode(Array(repeating: a, count: 13)) }
        #expect(throws: Failure.invalidCatalog) { try decode([a], active: UUID()) }
        #expect(throws: Failure.invalidCatalog) { try decode([a, Row(id: a.id, name: "Beta", symbol: "book.fill")]) }
        #expect(throws: Failure.invalidCatalog) { try decode([a, Row(name: "Beta", symbol: a.symbol)]) }
        #expect(throws: Failure.duplicateName) { try decode([a, Row(name: "ALPHA", symbol: "book.fill")]) }
        for invalid in ["", "  ", "A\u{0}B", "A\nB", String(repeating: "x", count: 41)] {
            #expect(throws: Failure.invalidName) { try decode([a, Row(name: invalid, symbol: "book.fill")]) }
        }
    }

    @Test func privateAtomicReplacementAndCorruptStorage() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        let file = root.appendingPathComponent("projects.json")
        func mode(_ url: URL) throws -> Int? {
            try manager.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        }
        var book = try ProjectBook(names: ["First", "Second"])
        try book.save(to: file)
        #expect(try mode(root) == 0o700)
        #expect(try mode(file) == 0o600)
        let original = try Data(contentsOf: file)
        let oldReader = try FileHandle(forReadingFrom: file)
        defer { try? oldReader.close() }
        try book.select(book.projects[1].id)
        try book.setLayout(.thirds, for: book.active)
        try book.save(to: file)
        #expect(try mode(file) == 0o600)
        #expect(try oldReader.readToEnd() == original)
        #expect(try ProjectBook.load(from: file) == book)
        #expect(try manager.contentsOfDirectory(atPath: root.path) == ["projects.json"])
        let corrupted = Data("{".utf8)
        try corrupted.write(to: file)
        #expect(throws: DecodingError.self) { _ = try ProjectBook.load(from: file) }
        #expect(try Data(contentsOf: file) == corrupted)
    }

    @Test func rejectsUnboundedGraphemesAndHiddenControls() throws {
        let boundary = "ab" + String(repeating: "\u{301}", count: 127)
        #expect(boundary.utf8.count == ProjectBook.maximumNameBytes)
        let book = try ProjectBook(names: [boundary, "Heart \u{2764}\u{FE0F}"])
        #expect(book.projects[0].name == boundary)
        for invalid in [boundary + "\u{301}", "\tA", "A\n", "A\u{200B}", "\u{202E}A", "A\u{2066}B",
                        "A\u{061C}B", "A\u{034F}B", "A\u{FEFF}B", "\u{FE0F}"] {
            #expect(throws: Failure.invalidName) { _ = try ProjectBook(names: [invalid]) }
        }
    }

    private func fixture(_ test: (URL, URL, ProjectBook) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("projects.json")
        let book = try ProjectBook.loadOrCreate(at: file, names: ["First", "Second"])
        try test(root, file, book)
    }

    private func rejected(_ file: URL, _ book: ProjectBook) {
        #expect(throws: Failure.invalidLocation) { _ = try ProjectBook.load(from: file) }
        #expect(throws: Failure.invalidLocation) { _ = try ProjectBook.loadOrCreate(at: file, names: ["New"]) }
        #expect(throws: Failure.invalidLocation) { try book.save(to: file) }
    }

    @Test func startupSeedsOnlyAbsentStorage() throws {
        try fixture { _, file, book in
            #expect(try ProjectBook.loadOrCreate(at: file, names: ["Different"]) == book)
            let invalid = Data("{".utf8)
            try invalid.write(to: file)
            #expect(throws: DecodingError.self) { _ = try ProjectBook.loadOrCreate(at: file, names: ["New"]) }
            #expect(try Data(contentsOf: file) == invalid)
        }
    }

    @Test func staleWritersCannotUndoExternalEditsOrRecreateMissingCatalogs() throws {
        try fixture { _, file, original in
            var external = original
            try external.rename(original.active, to: "External")
            try external.save(to: file, replacing: original)
            var stale = original
            try stale.setLayout(.halves, for: original.active)
            #expect(throws: Failure.invalidLocation) { try stale.save(to: file, replacing: original) }
            #expect(try ProjectBook.load(from: file) == external)
            try FileManager.default.removeItem(at: file)
            #expect(throws: Failure.invalidLocation) { try stale.save(to: file, replacing: external) }
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test func unsafeModesAreNeverRepairedOrReplaced() throws {
        try fixture { root, file, book in
            let original = try Data(contentsOf: file)
            for (url, mode, restore) in [(file, 0o644, 0o600), (file, 0o400, 0o600), (root, 0o755, 0o700)] {
                try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
                rejected(file, book)
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                #expect(attributes[.posixPermissions] as? Int == mode)
                #expect(try Data(contentsOf: file) == original)
                try FileManager.default.setAttributes([.posixPermissions: restore], ofItemAtPath: url.path)
            }
        }
    }

    @Test func refusesWritableAncestorsAndNonlocalOrAmbiguousPaths() throws {
        try fixture { root, file, book in
            let nested = root.appendingPathComponent("private/projects.json")
            try book.save(to: nested)
            let manager = FileManager.default
            try manager.setAttributes([.posixPermissions: 0o770], ofItemAtPath: root.path)
            rejected(nested, book)
            let attributes = try manager.attributesOfItem(atPath: root.path)
            #expect(attributes[.posixPermissions] as? Int == 0o770)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            rejected(root.appendingPathComponent("private/../projects.json"), book)
            rejected(try #require(URL(string: file.absoluteString + "%00suffix")), book)
            rejected(try #require(URL(string: "file://invalid.example" + file.path)), book)
            #expect(try ProjectBook.load(from: file) == book)
        }
    }

    @Test func concurrentWriterCannotReplaceALockedCatalog() throws {
        try fixture { root, file, book in
            let fd = Darwin.open(root.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY)
            try #require(fd >= 0)
            defer { close(fd) }
            try #require(flock(fd, LOCK_EX | LOCK_NB) == 0)
            rejected(file, book)
            try #require(flock(fd, LOCK_UN) == 0)
            #expect(try ProjectBook.load(from: file) == book)
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["projects.json"])
        }
    }

    @Test func rejectsLinksIncludingDanglingAndIntermediateLinks() throws {
        try fixture { root, file, book in
            let manager = FileManager.default
            let original = try Data(contentsOf: file)
            let alias = root.appendingPathComponent("alias")
            try manager.createSymbolicLink(at: alias, withDestinationURL: root)
            rejected(alias.appendingPathComponent("projects.json"), book)
            rejected(alias.appendingPathComponent("nested/projects.json"), book)
            #expect(!manager.fileExists(atPath: root.appendingPathComponent("nested").path))
            try manager.removeItem(at: alias)
            try manager.createSymbolicLink(at: alias, withDestinationURL: file)
            rejected(alias, book)
            try manager.removeItem(at: alias)
            try manager.linkItem(at: file, to: alias)
            rejected(file, book)
            try manager.removeItem(at: alias)
            #expect(try Data(contentsOf: file) == original)
            try manager.createSymbolicLink(atPath: alias.path, withDestinationPath: "missing")
            rejected(alias, book)
            #expect(try manager.destinationOfSymbolicLink(atPath: alias.path) == "missing")
        }
    }

    @Test func rejectsSpecialFilesAndOversizedInputBeforeReplacement() throws {
        try fixture { root, file, book in
            let oversized = Data(repeating: 0x20, count: 65_537)
            try oversized.write(to: file)
            rejected(file, book)
            #expect(try Data(contentsOf: file) == oversized)
            try FileManager.default.removeItem(at: file)
            try #require(mkfifo(file.path, 0o600) == 0)
            rejected(file, book)
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            rejected(file, book)
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["projects.json"])
        }
    }
}
