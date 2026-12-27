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
        try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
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

    @Test func failedRenamePreservesDestinationAndCleansStagingFile() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        let blocked = root.appendingPathComponent("reserved", isDirectory: false)
        try manager.createDirectory(at: blocked, withIntermediateDirectories: true)
        let marker = blocked.appendingPathComponent("unchanged")
        try Data([1]).write(to: marker)
        let book = try ProjectBook(names: ["Fixture"])
        #expect(throws: POSIXError.self) { try book.save(to: blocked) }
        #expect(try Data(contentsOf: marker) == Data([1]))
        #expect(try manager.contentsOfDirectory(atPath: root.path) == ["reserved"])
    }
}
