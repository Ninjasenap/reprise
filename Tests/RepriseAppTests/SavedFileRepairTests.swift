import Darwin
import Foundation
import RepriseCore
import RepriseMac
import SQLite3
import Testing
@testable import RepriseApp

/// Synthetic files in folders of their own. No dialog is shown, and nothing outside the temporary folder is read.
@MainActor
struct SavedFileRepairTests {
    private let files = FileManager.default

    // MARK: Shortcuts

    @Test func aShortcutFileThatCanBeReadStaysWhereItIs() throws {
        try withRoot { root in
            let store = ShortcutStore(directory: root)
            #expect(store.problem() == .unknown)
            #expect(throws: ShortcutStore.Failure.changed) { _ = try store.setAside() }
            #expect(try names(root).isEmpty)

            let saved = try variant()
            try store.save(saved, replacing: .defaults)
            #expect(store.problem() == .unknown)
            #expect(throws: ShortcutStore.Failure.changed) { _ = try store.setAside() }
            #expect(try names(root) == ["shortcuts.sqlite"])
            #expect(try store.load() == saved)
        }
    }

    @Test func aDamagedShortcutFileIsSetAsideByteForByte() throws {
        try withRoot { root in
            let store = ShortcutStore(directory: root)
            let garbage = Data(repeating: 0x5A, count: 4_096)
            try write(garbage, to: shortcuts(root))
            #expect(throws: ShortcutStore.Failure.invalidContent) { _ = try store.load() }
            #expect(store.problem() == .content)
            #expect(SavedFileTrouble.canStartOver(.content))

            let now = Date()
            let name = try store.setAside(now: now)
            #expect(name.wholeMatch(of: /Undanlagda kortkommandon \d{4}-\d{2}-\d{2} \d{2}\.\d{2}\.\d{2}/) != nil)
            let aside = root.appendingPathComponent(name)
            #expect(try mode(aside) == 0o700)
            #expect(try names(root) == [name])
            #expect(try names(aside) == ["shortcuts.sqlite"])
            #expect(try Data(contentsOf: aside.appendingPathComponent("shortcuts.sqlite")) == garbage)

            // The next read gives the defaults, and a save makes a new file.
            #expect(store.problem() == .unknown)
            #expect(try store.load() == .defaults)
            let saved = try variant()
            try store.save(saved, replacing: .defaults)
            #expect(try store.load() == saved)

            // A second time within the same second gets a folder of its own. Nothing is overwritten.
            let other = Data(repeating: 0x33, count: 4_096)
            try write(other, to: shortcuts(root))
            let second = try store.setAside(now: now)
            #expect(second == name + " (2)")
            #expect(try Data(contentsOf: root.appendingPathComponent(second + "/shortcuts.sqlite")) == other)
            #expect(try Data(contentsOf: aside.appendingPathComponent("shortcuts.sqlite")) == garbage)

            // With nothing left to move, no folder is made.
            #expect(throws: ShortcutStore.Failure.changed) { _ = try store.setAside(now: now) }
            #expect(try names(root) == [name, second])
        }
    }

    @Test(arguments: ["-journal", "-wal", "-shm"])
    func filesBesideTheShortcutFileFollowIt(suffix: String) throws {
        try withRoot { root in
            let store = ShortcutStore(directory: root)
            let saved = try variant()
            try store.save(saved, replacing: .defaults)
            let original = try Data(contentsOf: shortcuts(root))
            let beside = root.appendingPathComponent("shortcuts.sqlite" + suffix)
            try write(Data("synthetic".utf8), to: beside)
            #expect(throws: ShortcutStore.Failure.sidecar) { _ = try store.load() }
            #expect(store.problem() == .sidecar)

            let name = try store.setAside()
            let aside = root.appendingPathComponent(name)
            #expect(try names(root) == [name])
            #expect(try names(aside) == ["shortcuts.sqlite", "shortcuts.sqlite" + suffix])
            #expect(try Data(contentsOf: aside.appendingPathComponent("shortcuts.sqlite")) == original)
            #expect(try store.load() == .defaults)

            // A file beside a shortcut file that is no longer there is moved alone.
            try write(Data("synthetic".utf8), to: beside)
            #expect(store.problem() == .sidecar)
            let second = try store.setAside()
            #expect(try names(root.appendingPathComponent(second)) == ["shortcuts.sqlite" + suffix])
            #expect(try store.load() == .defaults)
        }
    }

    @Test func aShortcutFileThatIsALinkOrSharedIsSetAsideWithoutItsTarget() throws {
        try withRoot { root in
            let store = ShortcutStore(directory: root)
            let saved = try variant()
            try store.save(saved, replacing: .defaults)
            try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: shortcuts(root).path)
            #expect(throws: ShortcutStore.Failure.unsafeFile) { _ = try store.load() }
            #expect(store.problem() == .database)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: shortcuts(root).path)

            let target = root.appendingPathComponent("synthetic.sqlite")
            try files.moveItem(at: shortcuts(root), to: target)
            try files.createSymbolicLink(at: shortcuts(root), withDestinationURL: target)
            let original = try Data(contentsOf: target)
            #expect(store.problem() == .database)

            let name = try store.setAside()
            #expect(try names(root) == [name, "synthetic.sqlite"])
            #expect(try Data(contentsOf: target) == original)
            let moved = root.appendingPathComponent(name + "/shortcuts.sqlite")
            #expect(try files.destinationOfSymbolicLink(atPath: moved.path) == target.path)
            #expect(try store.load() == .defaults)
        }
    }

    @Test func aShortcutFileFromALaterVersionIsNamedAndStays() throws {
        try withRoot { root in
            let store = ShortcutStore(directory: root)
            try store.save(try variant(), replacing: .defaults)
            // The schema version is the big-endian word at offset 60 of the header.
            var bytes = try Data(contentsOf: shortcuts(root))
            bytes.replaceSubrange(60..<64, with: [0, 0, 0, 2])
            try write(bytes, to: shortcuts(root))

            #expect(throws: ShortcutStore.Failure.newer) { _ = try store.load() }
            #expect(store.problem() == .newer)
            #expect(!SavedFileTrouble.canStartOver(.newer))
            #expect(throws: ShortcutStore.Failure.changed) { _ = try store.setAside() }
            #expect(try names(root) == ["shortcuts.sqlite"])
            #expect(try Data(contentsOf: shortcuts(root)) == bytes)

            // The same bytes from another program are not Reprise's own, so they are only damaged.
            bytes.replaceSubrange(68..<72, with: [0, 0, 0, 7])
            try write(bytes, to: shortcuts(root))
            #expect(store.problem() == .content)
        }
    }

    @Test func aShortcutFolderInUseOrSharedIsNamedAndNothingMoves() throws {
        try withRoot { root in
            let store = ShortcutStore(directory: root)
            let garbage = Data(repeating: 0x5A, count: 4_096)
            try write(garbage, to: shortcuts(root))

            let held = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            try #require(held >= 0)
            defer { close(held) }
            try #require(flock(held, LOCK_EX | LOCK_NB) == 0)
            #expect(store.problem() == .busy)
            #expect(!SavedFileTrouble.canStartOver(.busy))
            #expect(throws: ShortcutStore.Failure.busy) { _ = try store.setAside() }
            try #require(flock(held, LOCK_UN) == 0)
            #expect(store.problem() == .content)

            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            #expect(store.problem() == .folder)
            #expect(!SavedFileTrouble.canStartOver(.folder))
            #expect(throws: ShortcutStore.Failure.unsafeLocation) { _ = try store.setAside() }
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            #expect(try names(root) == ["shortcuts.sqlite"])
            #expect(try Data(contentsOf: shortcuts(root)) == garbage)
        }
    }

    // MARK: Links

    @Test func aLinkListThatCanBeReadStaysWhereItIs() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            #expect(store.problem() == .unknown)
            #expect(throws: DurableFailure.conflict) { _ = try store.setAside() }
            #expect(try names(root).isEmpty)

            let saved = try link()
            try store.save([saved], replacing: [])
            #expect(store.problem() == .unknown)
            #expect(throws: DurableFailure.conflict) { _ = try store.setAside() }
            #expect(try names(durable(root)) == ["links.sqlite"])
            #expect(try store.load() == [saved])
            #expect(store.location.path.hasSuffix("/Durable"))
        }
    }

    @Test func aDamagedLinkListIsSetAsideByteForByte() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            try store.save([try link()], replacing: [])
            let garbage = Data("not a database".utf8)
            try write(garbage, to: links(root))
            // A copy from an older version is not part of the list and stays.
            try write(Data("kept".utf8), to: durable(root).appendingPathComponent("links-v1.sqlite"))
            #expect(throws: DurableFailure.storage) { _ = try store.load() }
            #expect(store.problem() == .content)

            let now = Date()
            let name = try store.setAside(now: now)
            #expect(name.wholeMatch(of: /Undanlagda kopplingar \d{4}-\d{2}-\d{2} \d{2}\.\d{2}\.\d{2}/) != nil)
            let aside = durable(root).appendingPathComponent(name)
            #expect(try mode(aside) == 0o700)
            #expect(try names(root) == ["Durable"])
            #expect(try names(durable(root)) == [name, "links-v1.sqlite"])
            #expect(try names(aside) == ["links.sqlite"])
            #expect(try Data(contentsOf: aside.appendingPathComponent("links.sqlite")) == garbage)

            // The next read gives an empty list, and a save makes a new one.
            #expect(store.problem() == .unknown)
            #expect(try store.load().isEmpty)
            let saved = try link("test.synthetic.two")
            try store.save([saved], replacing: [])
            #expect(try store.load() == [saved])

            try write(garbage, to: links(root))
            #expect(try store.setAside(now: now) == name + " (2)")
            #expect(throws: DurableFailure.conflict) { _ = try store.setAside(now: now) }
            #expect(try Data(contentsOf: aside.appendingPathComponent("links.sqlite")) == garbage)
        }
    }

    @Test(arguments: ["DELETE FROM apps", "PRAGMA user_version = 1", "PRAGMA user_version = 2",
                      "CREATE TABLE extra (value TEXT)", "PRAGMA application_id = 7"])
    func alteredLinksCountAsDamaged(sql: String) throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            try store.save([try link()], replacing: [])
            try execute(sql, in: links(root))
            #expect(throws: DurableFailure.storage) { _ = try store.load() }
            #expect(store.problem() == .content)
            let name = try store.setAside()
            #expect(try names(durable(root)) == [name])
            #expect(try store.load().isEmpty)
        }
    }

    @Test func aLinkListFromALaterVersionIsNamedAndStays() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            let saved = try link()
            try store.save([saved], replacing: [])
            try execute("PRAGMA user_version = 4", in: links(root))
            let bytes = try Data(contentsOf: links(root))

            #expect(throws: DurableFailure.storage) { _ = try store.load() }
            #expect(throws: DurableFailure.storage) { try store.save([], replacing: [saved]) }
            #expect(store.problem() == .newer)
            #expect(throws: DurableFailure.conflict) { _ = try store.setAside() }
            #expect(try names(durable(root)) == ["links.sqlite"])
            #expect(try Data(contentsOf: links(root)) == bytes)
        }
    }

    @Test func filesBesideTheLinkListFollowIt() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            try store.save([try link()], replacing: [])
            let original = try Data(contentsOf: links(root))

            for suffix in ["-wal", "-shm"] {
                let beside = durable(root).appendingPathComponent("links.sqlite" + suffix)
                try write(Data(), to: beside)
                #expect(store.problem() == .sidecar)
                try files.removeItem(at: beside)
            }
            #expect(store.problem() == .unknown)

            // A journal that others can read is not SQLite's own, so the list is not opened with it.
            let journal = durable(root).appendingPathComponent("links.sqlite-journal")
            try write(Data("synthetic".utf8), to: journal)
            try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path)
            #expect(throws: DurableFailure.storage) { _ = try store.load() }
            #expect(store.problem() == .journal)
            #expect(SavedFileTrouble.canStartOver(.journal))

            let name = try store.setAside()
            let aside = durable(root).appendingPathComponent(name)
            #expect(try names(durable(root)) == [name])
            #expect(try names(aside) == ["links.sqlite", "links.sqlite-journal"])
            #expect(try Data(contentsOf: aside.appendingPathComponent("links.sqlite")) == original)
            #expect(try store.load().isEmpty)

            // A journal without its list is moved alone.
            try write(Data("synthetic".utf8), to: journal)
            #expect(store.problem() == .journal)
            let second = try store.setAside()
            #expect(try names(durable(root).appendingPathComponent(second)) == ["links.sqlite-journal"])
            #expect(try store.load().isEmpty)
        }
    }

    @Test func aLinkListInUseOrInASharedFolderIsNamedAndNothingMoves() throws {
        try withRoot { root in
            let store = DurableStore(directory: root)
            let saved = try link()
            try store.save([saved], replacing: [])

            // Another copy of Reprise holds the folder.
            let held = open(durable(root).path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            try #require(held >= 0)
            defer { close(held) }
            try #require(flock(held, LOCK_EX | LOCK_NB) == 0)
            #expect(throws: DurableFailure.storage) { _ = try store.load() }
            #expect(store.problem() == .busy)
            #expect(throws: DurableFailure.storage) { _ = try store.setAside() }
            try #require(flock(held, LOCK_UN) == 0)
            #expect(store.problem() == .unknown)

            // Another program holds the database itself.
            var other: OpaquePointer?
            defer { sqlite3_close(other) }
            try #require(sqlite3_open_v2(links(root).path, &other, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
            try #require(sqlite3_exec(other, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
            #expect(throws: DurableFailure.storage) { _ = try store.load() }
            #expect(store.problem() == .busy)
            #expect(throws: DurableFailure.conflict) { _ = try store.setAside() }
            try #require(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
            #expect(store.problem() == .unknown)

            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: durable(root).path)
            #expect(store.problem() == .folder)
            #expect(throws: DurableFailure.storage) { _ = try store.setAside() }
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: durable(root).path)

            try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: links(root).path)
            #expect(store.problem() == .database)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: links(root).path)

            #expect(try names(durable(root)) == ["links.sqlite"])
            #expect(try store.load() == [saved])
        }
    }

    // MARK: Words and steps

    @Test func startingOverIsOfferedOnlyWhereTheFileIsAtFault() {
        let offered: Set<ProjectStore.StartProblem> = [.sidecar, .journal, .database, .content, .legacy]
        let all: [ProjectStore.StartProblem] = [.busy, .folder, .sidecar, .journal, .database, .content, .newer,
                                                .legacy, .unknown]
        for problem in all {
            #expect(SavedFileTrouble.canStartOver(problem) == offered.contains(problem))
            for file in SavedFileTrouble.File.allCases {
                for idle in [false, true] {
                    let text = SavedFileTrouble.message(problem, for: file, idle: idle)
                    #expect(text.contains("Börja om") == offered.contains(problem), "\(problem) \(file)")
                    #expect(text.contains("raderar inget") == offered.contains(problem))
                    for word in ["projekt", "Projekt", "genväg", "Genväg", "SQLite-databas", "  "] {
                        #expect(!text.contains(word), "\(problem) \(file) \(word)")
                    }
                }
            }
        }
        for file in SavedFileTrouble.File.allCases {
            #expect(SavedFileTrouble.message(.newer, for: file).contains("nyare version av Reprise"))
            #expect(SavedFileTrouble.message(.newer, for: file).contains("ska inte bytas ut"))
            #expect(SavedFileTrouble.message(.busy, for: file).contains("Ett annat program använder"))
            #expect(SavedFileTrouble.message(.busy, for: file).contains("Försök igen"))
            #expect(SavedFileTrouble.confirmMessage(file).contains("Inget raderas."))
            #expect(SavedFileTrouble.notMovedMessage(file).contains("Inget har raderats."))
        }
        // Without one registered shortcut the text does not claim that the defaults are in use.
        #expect(SavedFileTrouble.message(.content, for: .shortcuts, idle: true).contains("inga kortkommandon är aktiva"))
        #expect(SavedFileTrouble.message(.content, for: .shortcuts, idle: false).contains("De förvalda gäller så länge."))
        #expect(SavedFileTrouble.moved(to: "Undanlagda kortkommandon 2026-01-02 03.04.05", .shortcuts)
            == "De förvalda kortkommandona gäller nu. Den gamla filen ligger i mappen Undanlagda kortkommandon 2026-01-02 03.04.05.")
        #expect(SavedFileTrouble.moved(to: "Undanlagda kopplingar 2026-01-02 03.04.05", .links)
            == "Listan är tom. Den gamla ligger i mappen Undanlagda kopplingar 2026-01-02 03.04.05 i mappen Durable.")
        #expect(SavedFileTrouble.notMovedMessage(.shortcuts).contains(ShortcutStore.asideLabel))
        #expect(SavedFileTrouble.notMovedMessage(.links).contains(DurableStore.asideLabel))
    }

    @Test func nothingMovesBeforeTheUserHasAgreed() throws {
        try withRoot { root in
            let store = ShortcutStore(directory: root)
            let garbage = Data(repeating: 0x5A, count: 4_096)
            try write(garbage, to: shortcuts(root))
            var asked: [String] = [], told: [String] = []

            var repair = SavedFileRepair(confirm: { title, message, button in
                asked.append(contentsOf: [title, message, button])
                return false
            }, tell: { title, message in told.append(contentsOf: [title, message]) }, show: { _ in })
            #expect(repair.startOver(.shortcuts) { try store.setAside() } == .cancelled)
            #expect(asked == [SavedFileTrouble.confirmTitle(.shortcuts), SavedFileTrouble.confirmMessage(.shortcuts), "Börja om"])
            #expect(try names(root) == ["shortcuts.sqlite"])
            #expect(try Data(contentsOf: shortcuts(root)) == garbage)

            repair.confirm = { _, _, _ in true }
            guard case .moved(let folder) = repair.startOver(.shortcuts, setAside: { try store.setAside() }) else {
                Issue.record("The damaged file was not moved")
                return
            }
            #expect(try names(root) == [folder])
            #expect(told.isEmpty)

            // The file can be read by now, so it stays, and the user is told that nothing was removed.
            #expect(repair.startOver(.shortcuts) { try store.setAside() } == .notMoved)
            #expect(told == [SavedFileTrouble.notMovedTitle, SavedFileTrouble.notMovedMessage(.shortcuts)])
            #expect(try names(root) == [folder])
        }
    }

    // MARK: Helpers

    private func withRoot(_ body: (URL) throws -> Void) throws {
        let root = files.temporaryDirectory.appendingPathComponent("SavedFileRepairTests-\(UUID().uuidString)",
                                                                   isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer {
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? files.removeItem(at: root)
        }
        try body(root)
    }

    private func shortcuts(_ root: URL) -> URL { root.appendingPathComponent("shortcuts.sqlite", isDirectory: false) }
    private func durable(_ root: URL) -> URL { root.appendingPathComponent("Durable", isDirectory: true) }
    private func links(_ root: URL) -> URL { durable(root).appendingPathComponent("links.sqlite", isDirectory: false) }

    private func names(_ folder: URL) throws -> [String] { try files.contentsOfDirectory(atPath: folder.path).sorted() }

    private func mode(_ url: URL) throws -> Int? {
        try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }

    /// Replaces the file with private content, as a program other than Reprise might leave it.
    private func write(_ data: Data, to url: URL) throws {
        try? files.removeItem(at: url)
        try #require(files.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]))
    }

    /// A valid set that differs from the defaults, without assuming which defaults are in use.
    private func variant() throws -> ShortcutSettings {
        for modifiers in ShortcutSettings.Modifiers.allCases {
            for key in ShortcutSettings.keys {
                var candidate = ShortcutSettings.defaults
                candidate.choices[0].key = key
                candidate.choices[0].modifiers = modifiers
                if candidate != .defaults, (try? candidate.bindings()) != nil { return candidate }
            }
        }
        throw ShortcutStore.Failure.notSaved
    }

    private func link(_ id: String = "test.synthetic.one") throws -> DurableLink {
        let app = try #require(LinkApp(bundleID: id, team: "ABCDE12345",
                                       requirement: "identifier \"\(id)\" and anchor apple generic"))
        return try #require(DurableLink(app: app, workspaces: [UUID()]))
    }

    private func execute(_ sql: String, in file: URL) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
    }
}
