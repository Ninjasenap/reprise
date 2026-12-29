import AppKit
import RepriseCore
import SwiftUI
import Testing
@testable import RepriseApp

struct ThemeModelTests {
    @Test func presetsAreCompleteUniqueAndValid() {
        #expect(DialTheme.presets.map(\.name) == [
            "Reprise", "Forest", "Darcula", "macOS Dark", "macOS Light", "Nord", "Dracula",
            "Solarized Light", "Solarized Dark", "Gruvbox", "Tokyo Night",
        ])
        #expect(ThemeState.initial.isValid && ThemeState.initial.current == .reprise)
        for theme in DialTheme.presets {
            #expect(theme.issues.isEmpty, "\(theme.name): \(theme.issues)")
            let active = theme.colors[.active], candidate = theme.colors[.candidate]
            #expect(active.blue > active.red, "\(theme.name)")
            #expect(candidate.red > candidate.blue, "\(theme.name)")
        }
    }

    @Test(arguments: [false, true])
    func resolvedTextIsLegible(highContrast: Bool) {
        let minimum = highContrast ? 7.0 : 4.5
        for theme in DialTheme.presets {
            let palette = DialPalette(theme: theme, highContrast: highContrast)
            for surface in [palette.base, palette.panel] {
                for text in [palette.paper, palette.quiet, palette.accent] {
                    #expect(text.contrast(with: surface) >= minimum, "\(theme.name)")
                }
            }
            for fill in palette.sectorFill { #expect(palette.paper.contrast(with: fill) >= minimum, "\(theme.name)") }
            #expect(palette.stroke.contrast(with: palette.base) >= 3, "\(theme.name)")
            for fill in palette.activeFill { #expect(palette.onActive.contrast(with: fill) >= 4.5, "\(theme.name)") }
            for fill in palette.candidateFill { #expect(palette.onCandidate.contrast(with: fill) >= 4.5, "\(theme.name)") }
            #expect(palette.activeCheck.contrast(with: palette.onActive) >= 4.5, "\(theme.name)")
            for (fill, ink) in zip(palette.zones, palette.zoneInks) {
                #expect(ink.contrast(with: fill) >= 4.5, "\(theme.name)")
            }
        }
    }

    @Test func colorTextIsCanonical() {
        #expect(ThemeColor(hex: "00A0FF")?.hex == "00A0FF")
        for bad in ["", "00a0ff", "#00A0F", "+0A0FF", "00A0FF0", "GGGGGG"] { #expect(ThemeColor(hex: bad) == nil) }
        let stored = DialTheme.reprise.colors.stored
        #expect(ThemeColors(stored: stored) == DialTheme.reprise.colors)
        for bad in ["", stored + " ", stored + " 000000", String(stored.dropLast(7))] {
            #expect(ThemeColors(stored: bad) == nil)
        }
        #expect(abs(ThemeColor.black.contrast(with: .white) - 21) < 0.001)
    }

    @Test func validationExplainsEachProblem() {
        var theme = DialTheme.reprise.copy()
        #expect(theme.issues.isEmpty)
        for name in ["", " A", "A\nB", "A\u{202E}B", String(repeating: "x", count: 41)] {
            theme.name = name
            #expect(theme.issues == [.name])
        }
        theme.name = "reprise"
        #expect(ThemeState.initial.issues(for: theme) == [.duplicateName])

        theme.name = "Test"
        theme.colors[.text] = theme.colors[.panel]
        #expect(theme.issues.contains(.textContrast))
        theme.colors = DialTheme.reprise.colors
        theme.colors[.candidate] = theme.colors[.active]
        #expect(theme.issues == [.activeCandidate])
    }
}

@MainActor
struct ThemeStoreTests {
    private let files = FileManager.default

    private func withRoot(_ test: (URL) throws -> Void) throws {
        let path = files.temporaryDirectory.path
        let temporary = URL(fileURLWithPath: path.hasPrefix("/var/") ? "/private" + path : path)
        let root = temporary.appendingPathComponent("Reprise-Theme-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        try test(root)
    }

    private func mode(_ url: URL) throws -> Int {
        try #require(files.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber).intValue
    }

    private func custom(_ name: String) -> DialTheme {
        var theme = DialTheme.reprise.copy()
        theme.name = name
        return theme
    }

    @Test func sharedLibraryNeverUsesDiskInTests() {
        #expect(ThemeLibrary.shared.state == .initial)
        #expect(throws: ThemeFailure.unavailable) { try ThemeLibrary.shared.select("nord") }
        #expect(ThemeLibrary.shared.state == .initial)
    }

    @Test func readingDoesNotCreateAnything() throws {
        try withRoot { root in
            let directory = root.appendingPathComponent("Reprise", isDirectory: true)
            let library = ThemeLibrary(directory: directory)
            library.reload()
            try library.select(DialTheme.reprise.id) // Already selected, so nothing to save.
            #expect(library.loadError == nil && library.current == .reprise)
            #expect(!files.fileExists(atPath: directory.path))
        }
    }

    @Test func savesEditsReloadsAndDeletesPrivately() throws {
        try withRoot { root in
            let directory = root.appendingPathComponent("Reprise", isDirectory: true)
            let library = ThemeLibrary(directory: directory)
            var theme = custom("  Kväll 'ö'  ")
            try library.save(theme)
            #expect(try mode(directory) == 0o700)
            #expect(try mode(directory.appendingPathComponent(ThemeStore.fileName)) == 0o600)
            #expect(try files.contentsOfDirectory(atPath: directory.path) == [ThemeStore.fileName])

            let other = ThemeLibrary(directory: directory)
            other.reload()
            #expect(other.current.name == "Kväll 'ö'" && other.current.id == theme.id)

            theme.name = "Natt"
            theme.colors[.candidate] = ThemeColor(0xFFB340)
            try library.save(theme)
            #expect(library.state.custom == [theme])
            other.reload()
            #expect(other.current == theme)

            try library.delete(theme.id)
            #expect(library.state == .initial)
            other.reload()
            #expect(other.state == .initial)
        }
    }

    @Test func rejectsInvalidThemesAndStaleWriters() throws {
        try withRoot { root in
            let first = ThemeLibrary(directory: root), second = ThemeLibrary(directory: root)
            var unreadable = custom("Oläslig")
            unreadable.colors[.text] = unreadable.colors[.background]
            #expect(throws: ThemeFailure.invalid) { try first.save(unreadable) }
            #expect(throws: ThemeFailure.invalid) { try first.save(.reprise) }
            #expect(throws: ThemeFailure.invalid) { try first.select("missing") }
            #expect(try files.contentsOfDirectory(atPath: root.path).isEmpty)

            try first.select("nord")
            #expect(throws: ThemeFailure.conflict) { try second.select("gruvbox") }
            #expect(second.state == .initial)
            second.reload()
            #expect(second.current.id == "nord")
            try second.select("gruvbox")
        }
    }

    @Test func refusesLinksLoosePermissionsAndSidecars() throws {
        try withRoot { root in
            let directory = root.appendingPathComponent("Reprise", isDirectory: true)
            let database = directory.appendingPathComponent(ThemeStore.fileName)
            let library = ThemeLibrary(directory: directory)
            try library.select("nord")
            @MainActor func expectRefusal() {
                #expect(throws: ThemeFailure.unsafeStorage) { try ThemeStore(directory: directory).load() }
                #expect(throws: ThemeFailure.unsafeStorage) { try library.select("gruvbox") }
                #expect(library.current.id == "nord")
            }

            for (url, loose, strict) in [(database, 0o644, 0o600), (directory, 0o755, 0o700)] {
                try files.setAttributes([.posixPermissions: loose], ofItemAtPath: url.path)
                expectRefusal()
                try files.setAttributes([.posixPermissions: strict], ofItemAtPath: url.path)
            }

            let sidecar = directory.appendingPathComponent(ThemeStore.fileName + "-journal")
            try Data([1]).write(to: sidecar)
            expectRefusal()
            try files.removeItem(at: sidecar)

            let moved = root.appendingPathComponent("moved.sqlite")
            try files.moveItem(at: database, to: moved)
            try files.createSymbolicLink(at: database, withDestinationURL: moved)
            expectRefusal()
            try files.removeItem(at: database)
            try files.moveItem(at: moved, to: database)

            let alias = root.appendingPathComponent("Alias", isDirectory: true)
            try files.createSymbolicLink(at: alias, withDestinationURL: directory)
            #expect(throws: ThemeFailure.unsafeStorage) { try ThemeStore(directory: alias).load() }
            #expect(try ThemeStore(directory: directory).load()?.selected == "nord")
        }
    }

    @Test func leavesDamagedDatabaseUntouched() throws {
        try withRoot { root in
            let database = root.appendingPathComponent(ThemeStore.fileName)
            let damaged = Data("not a database".utf8)
            try #require(files.createFile(atPath: database.path, contents: damaged,
                                          attributes: [.posixPermissions: 0o600]))
            let library = ThemeLibrary(directory: root)
            library.reload()
            #expect(library.loadError == .unsafeStorage && library.current == .reprise)
            #expect(throws: ThemeFailure.unsafeStorage) { try library.select("nord") }
            #expect(try Data(contentsOf: database) == damaged)
            #expect(try files.contentsOfDirectory(atPath: root.path) == [ThemeStore.fileName])
        }
    }
}

@MainActor
struct ThemeRenderingTests {
    private func bitmap(_ view: some View) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    }

    private func brightness(_ image: NSBitmapImageRep, x: Int, y: Int) throws -> CGFloat {
        let color = try #require(image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        return (color.redComponent + color.greenComponent + color.blueComponent) / 3
    }

    @Test(arguments: [false, true])
    func bothViewsUseTheTheme(highContrast: Bool) throws {
        var book = try ProjectBook(names: ["North", "East", "South", "West"])
        var options = book.projects[0].options
        options.highContrast = highContrast
        try book.setOptions(options, for: book.active)
        let items = book.projects.map { DialItem(project: $0, windows: [DialWindow(app: "Editor")]) }
        let state = Krans(ids: items.map(\.id), active: book.active, diameter: 392, opening: .zero,
                          windows: [1, 1, 1, 1])

        for (id, light) in [("macos-light", true), ("tokyo-night", false)] {
            let theme = try #require(DialTheme.presets.first { $0.id == id })
            let krans = try bitmap(KransView(items: items, active: book.active, state: state, theme: theme,
                                             select: { _ in }, changePage: {}, cancel: {})
                .frame(width: 392, height: 392))
            // Inside East's sector, away from its label.
            #expect(try (brightness(krans, x: 296, y: 148) > 0.5) == light)
            var open = state
            open.step(backwards: false)
            let ring = KransView(items: items, active: book.active, state: open, theme: theme,
                                 select: { _ in }, changePage: {}, cancel: {})
            let dial = try bitmap(DialView(ring: ring, frame: CGRect(x: 0, y: 120, width: 392, height: 392)) { _, _ in }
                .frame(width: 392, height: 512))
            // In the fan's surface, between the ring and the only icon.
            #expect(try (brightness(dial, x: 196, y: 114) > 0.5) == light)
        }
    }
}
