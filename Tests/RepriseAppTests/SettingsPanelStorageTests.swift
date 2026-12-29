import AppKit
import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// Synthetic storage checks. No panel is shown and no real workspace data is read.
@MainActor
struct SettingsPanelStorageTests {
    private static let maximumProjects = 12
    private static let minimumProjects = 2

    // MARK: Workspaces

    @Test func createsUpToLimitAndPersists() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)

        while desktop.book.projects.count < Self.maximumProjects {
            let count = desktop.book.projects.count
            let name = "Syntet \(count + 1)"
            let before = desktop.revision
            let focused = try apply(.create(name), to: desktop)
            #expect(focused)
            try #require(desktop.book.projects.count == count + 1)
            #expect(desktop.book.projects.contains { $0.name == name })
            #expect(desktop.revision != before)
        }

        let full = desktop.book
        let revision = desktop.revision
        #expect(throws: (any Error).self) {
            try apply(.create("Syntet extra"), to: desktop)
        }
        #expect(desktop.book == full)
        #expect(desktop.revision == revision)
        try expectPersisted(desktop, in: root)
    }

    @Test func refusesStaleRevisionAndWrongVisit() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)
        let stale = desktop.revision
        let focused = try apply(.create("Syntet ny"), to: desktop)
        #expect(focused)

        let book = desktop.book
        let revision = desktop.revision
        let inactive = try inactiveID(in: desktop)
        let actions: [SettingsProjectAction] = [
            .create("Syntet nekad"),
            .rename(inactive, "Syntet nekad"),
            .remove(inactive),
            .icon(inactive, "airplane"),
        ]
        for action in actions {
            #expect(throws: (any Error).self) {
                try SettingsProjects.apply(
                    action, to: desktop, revision: stale, visit: desktop.visit
                )
            }
            #expect(throws: (any Error).self) {
                try SettingsProjects.apply(
                    action, to: desktop, revision: revision, visit: UUID()
                )
            }
        }
        #expect(desktop.book == book)
        #expect(desktop.revision == revision)
        try expectPersisted(desktop, in: root)
    }

    @Test func aChosenIconIsSavedAtOnceAndSurvivesARename() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)
        let id = try inactiveID(in: desktop)
        func icon() -> String? { desktop.book.projects.first { $0.id == id }?.icon }
        _ = try apply(.rename(id, "Musik"), to: desktop)
        #expect(icon() == "music.note")
        _ = try apply(.icon(id, "airplane"), to: desktop)
        _ = try apply(.rename(id, "Foto"), to: desktop)
        #expect(icon() == "airplane")
        try expectPersisted(desktop, in: root)
        _ = try apply(.icon(id, nil), to: desktop)
        #expect(icon() == "camera.fill")
        #expect(desktop.book.projects.first { $0.id == id }?.options == .empty)
        try expectPersisted(desktop, in: root)
    }

    @Test func everyIconExists() {
        for icon in WorkspaceIcon.choices {
            #expect(NSImage(systemSymbolName: icon.symbol, accessibilityDescription: nil) != nil, "\(icon.symbol)")
        }
    }

    @Test func renamesInactiveWorkspaceAndPersists() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)
        let active = desktop.active.id
        let ids = desktop.book.projects.map(\.id)
        let inactive = try inactiveID(in: desktop)

        let focused = try apply(.rename(inactive, "Syntet namn"), to: desktop)
        #expect(focused)
        let renamed = desktop.book.projects.first { $0.id == inactive }
        #expect(renamed?.name == "Syntet namn")
        #expect(desktop.book.projects.map(\.id) == ids)
        #expect(desktop.active.id == active)
        try expectPersisted(desktop, in: root)
    }

    @Test func removesInactiveDownToMinimumAndPersists() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)
        let active = desktop.active.id

        while desktop.book.projects.count > Self.minimumProjects {
            let count = desktop.book.projects.count
            let inactive = try inactiveID(in: desktop)
            let focused = try apply(.remove(inactive), to: desktop)
            #expect(focused)
            try #require(desktop.book.projects.count == count - 1)
            #expect(!desktop.book.projects.contains { $0.id == inactive })
            #expect(desktop.active.id == active)
        }

        let smallest = desktop.book
        let last = try inactiveID(in: desktop)
        #expect(throws: (any Error).self) {
            try apply(.remove(last), to: desktop)
        }
        #expect(desktop.book == smallest)
        try expectPersisted(desktop, in: root)
    }

    // MARK: Shortcuts

    @Test func absentFileLoadsValidDefaults() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let loaded = try ShortcutStore(directory: root).load()
        #expect(loaded == ShortcutSettings.defaults)
        #expect(loaded.choices.count == HotKeys.bindings.count)
        let bindings = try loaded.bindings()
        #expect(bindings.count == loaded.choices.count)
    }

    @Test func savesPrivateDatabaseAndReplacesIt() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShortcutStore(directory: root)
        let first = try variant(of: .defaults, at: 0)
        try store.save(first, replacing: .defaults)
        let loadedFirst = try ShortcutStore(directory: root).load()
        #expect(loadedFirst == first)

        let file = databaseURL(in: root)
        let header = try Data(contentsOf: file).prefix(16)
        #expect(header == Data("SQLite format 3\0".utf8))
        let before = try attributes(of: file)
        #expect(before.mode == 0o600)

        let second = try variant(of: first, at: 1)
        try store.save(second, replacing: first)
        let loadedSecond = try ShortcutStore(directory: root).load()
        #expect(loadedSecond == second)
        let after = try attributes(of: file)
        #expect(after.mode == 0o600)
        #expect(after.inode != before.inode)
    }

    @Test func refusesStaleShortcutSave() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShortcutStore(directory: root)
        let first = try variant(of: .defaults, at: 0)
        let second = try variant(of: first, at: 1)
        try store.save(first, replacing: .defaults)
        #expect(throws: (any Error).self) {
            try store.save(second, replacing: .defaults)
        }
        let loaded = try store.load()
        #expect(loaded == first)
    }

    @Test func refusesInvalidShortcuts() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShortcutStore(directory: root)
        let saved = try variant(of: .defaults, at: 0)
        try store.save(saved, replacing: .defaults)

        var unknownKey = saved
        unknownKey.choices[0].key = "Å"
        var duplicate = saved
        duplicate.choices[1] = duplicate.choices[0]
        var incomplete = saved
        incomplete.choices.removeLast()

        for invalid in [unknownKey, duplicate, incomplete] {
            #expect(throws: ShortcutSettings.Problem.self) {
                try invalid.bindings()
            }
            #expect(throws: (any Error).self) {
                try store.save(invalid, replacing: saved)
            }
            let loaded = try store.load()
            #expect(loaded == saved)
        }
    }

    @Test func refusesUnsafeFileMode() throws {
        try withSavedShortcuts { store, saved, file in
            try setMode(0o644, at: file)
            expectRefusal(store, saved: saved)
        }
    }

    @Test func refusesUnsafeParentMode() throws {
        try withSavedShortcuts { store, saved, file in
            try setMode(0o755, at: file.deletingLastPathComponent())
            expectRefusal(store, saved: saved)
        }
    }

    @Test func refusesCorruptFileWithoutReplacingIt() throws {
        try withSavedShortcuts { store, saved, file in
            let garbage = Data(repeating: 0x5A, count: 4_096)
            try garbage.write(to: file)
            try setMode(0o600, at: file)
            expectRefusal(store, saved: saved)
            let remaining = try Data(contentsOf: file)
            #expect(remaining == garbage)
        }
    }

    @Test func refusesSymbolicLink() throws {
        try withSavedShortcuts { store, saved, file in
            let target = sibling(of: file)
            let manager = FileManager.default
            try manager.moveItem(at: file, to: target)
            try manager.createSymbolicLink(at: file, withDestinationURL: target)
            let original = try Data(contentsOf: target)
            expectRefusal(store, saved: saved)
            let remaining = try Data(contentsOf: target)
            #expect(remaining == original)
        }
    }

    @Test func refusesHardLink() throws {
        try withSavedShortcuts { store, saved, file in
            let other = sibling(of: file)
            try FileManager.default.linkItem(at: file, to: other)
            let original = try Data(contentsOf: other)
            expectRefusal(store, saved: saved)
            let remaining = try Data(contentsOf: other)
            #expect(remaining == original)
        }
    }

    @Test func refusesSidecarsWithoutTouchingTheOriginal() throws {
        for suffix in ["-journal", "-wal", "-shm"] {
            try withSavedShortcuts { store, saved, file in
                let sidecar = file.deletingLastPathComponent()
                    .appendingPathComponent(
                        file.lastPathComponent + suffix, isDirectory: false
                    )
                let content = Data("synthetic".utf8)
                try content.write(to: sidecar)
                try setMode(0o600, at: sidecar)
                let original = try Data(contentsOf: file)
                let before = try attributes(of: file)
                expectRefusal(store, saved: saved)
                let remaining = try Data(contentsOf: file)
                #expect(remaining == original, "Sidecar \(suffix)")
                let after = try attributes(of: file)
                #expect(after.inode == before.inode, "Sidecar \(suffix)")
                #expect(after.mode == before.mode, "Sidecar \(suffix)")
                let untouched = try Data(contentsOf: sidecar)
                #expect(untouched == content, "Sidecar \(suffix)")
            }
        }
    }

    @Test func refusesOversizedFile() throws {
        try withSavedShortcuts { store, saved, file in
            // Extend sparsely so the check does not write the full size.
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: 64 * 1_024 * 1_024)
            try handle.close()
            expectRefusal(store, saved: saved)
        }
    }

    // MARK: Zones

    @Test func appliesEveryZoneModifierToActiveWorkspaceOnly() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)
        let active = desktop.active.id
        let names = desktop.book.projects.map(\.name)
        let others = desktop.book.projects.filter { $0.id != active }
        try #require(!others.isEmpty)

        let books = try ZoneModifier.allCases.map { value in
            try SettingsZoneSelection(desktop).apply(value, to: desktop)
            #expect(desktop.active.options.dragModifier == value)
            #expect(desktop.active.id == active)
            #expect(desktop.book.projects.map(\.name) == names)
            #expect(desktop.book.projects.filter { $0.id != active } == others)
            try expectPersisted(desktop, in: root)
            return desktop.book
        }
        for index in books.indices {
            for other in books.indices where other > index {
                #expect(books[index] != books[other])
            }
        }

        // Returning to a value must restore the same book without other drift.
        for (value, book) in zip(ZoneModifier.allCases, books) {
            try SettingsZoneSelection(desktop).apply(value, to: desktop)
            #expect(desktop.book == book)
        }
        try expectPersisted(desktop, in: root)
    }

    @Test func refusesZoneSelectionFromBeforeWorkspaceRename() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = try Desktop(directory: root)
        let active = desktop.active.id
        let selection = SettingsZoneSelection(desktop)

        _ = try apply(.rename(active, "Syntet omdöpt"), to: desktop)
        try #require(desktop.book.projects.contains {
            $0.id == active && $0.name == "Syntet omdöpt"
        })
        let book = desktop.book
        let revision = desktop.revision

        for value in ZoneModifier.allCases {
            #expect(throws: (any Error).self) {
                try selection.apply(value, to: desktop)
            }
            #expect(desktop.book == book)
            #expect(desktop.revision == revision)
        }
        try expectPersisted(desktop, in: root)
    }

    #if DEBUG
    // MARK: Launcher menu

    /// The menu stays detached. No item is invoked and nothing is presented.
    @Test func launcherMenuKeepsFirstRowsAndPlacesSettingsNearTop() throws {
        let application = NSApplication.shared
        let wasActive = application.isActive
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppDelegate(testing: Desktop(directory: root))
        let guide = ShortcutGuide(failures: [])
        let menu = NSMenu()
        app.addLaunchers(to: menu, shortcuts: guide)

        try #require(menu.items.count >= 4)
        #expect(menu.items[0].title == "Visa Krans" + guide.dialSuffix)
        #expect(menu.items[1].title == "Sök arbetsyta…" + guide.searchSuffix)
        #expect(menu.items[2].title == "Granska projekt i Krans…")
        #expect(menu.items[3].title == "Inställningar…")
        #expect(menu.items[3].image != nil)
        #expect(menu.items.filter { $0.title == "Inställningar…" }.count == 1)
        #expect(application.isActive == wasActive)
    }
    #endif

    // MARK: Helpers

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "SettingsPanelStorageTests-\(UUID().uuidString)", isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        return root
    }

    private func apply(
        _ action: SettingsProjectAction, to desktop: Desktop
    ) throws -> Bool {
        try SettingsProjects.apply(
            action, to: desktop, revision: desktop.revision, visit: desktop.visit
        )
    }

    private func inactiveID(in desktop: Desktop) throws -> UUID {
        let active = desktop.active.id
        return try #require(desktop.book.projects.last { $0.id != active }).id
    }

    private func expectPersisted(_ desktop: Desktop, in root: URL) throws {
        let reopened = try Desktop(directory: root)
        #expect(reopened.book == desktop.book)
        #expect(reopened.revision == desktop.revision)
    }

    /// Find a different valid choice without assuming which defaults are in use.
    private func variant(
        of value: ShortcutSettings, at index: Int
    ) throws -> ShortcutSettings {
        var result: ShortcutSettings?
        search: for modifiers in ShortcutSettings.Modifiers.allCases {
            for key in ShortcutSettings.keys {
                var candidate = value
                candidate.choices[index].key = key
                candidate.choices[index].modifiers = modifiers
                guard candidate != value,
                      (try? candidate.bindings()) != nil else { continue }
                result = candidate
                break search
            }
        }
        return try #require(result)
    }

    private func withSavedShortcuts(
        _ body: (ShortcutStore, ShortcutSettings, URL) throws -> Void
    ) throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShortcutStore(directory: root)
        let saved = try variant(of: .defaults, at: 0)
        try store.save(saved, replacing: .defaults)
        let loaded = try store.load()
        try #require(loaded == saved)
        try body(store, saved, databaseURL(in: root))
    }

    private func expectRefusal(_ store: ShortcutStore, saved: ShortcutSettings) {
        #expect(throws: (any Error).self) {
            try store.load()
        }
        #expect(throws: (any Error).self) {
            try store.save(.defaults, replacing: saved)
        }
    }

    private func databaseURL(in root: URL) -> URL {
        root.appendingPathComponent("shortcuts.sqlite", isDirectory: false)
    }

    private func sibling(of file: URL) -> URL {
        file.deletingLastPathComponent()
            .appendingPathComponent("synthetic.sqlite", isDirectory: false)
    }

    private func setMode(_ mode: Int, at url: URL) throws {
        try FileManager.default.setAttributes(
            [.posixPermissions: mode], ofItemAtPath: url.path
        )
    }

    private func attributes(of url: URL) throws -> (mode: Int, inode: Int) {
        let values = try FileManager.default.attributesOfItem(atPath: url.path)
        let mode = try #require(values[.posixPermissions] as? NSNumber)
        let inode = try #require(values[.systemFileNumber] as? NSNumber)
        return (mode.intValue, inode.intValue)
    }
}
