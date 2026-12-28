#if DEBUG
import AppKit
import RepriseCore
@testable import RepriseApp
import Testing

/// Builds only the unattached layout menu, against a synthetic catalogue in a temporary directory.
@MainActor
struct ZoneModifierMenuTests {
    private func withApp(_ test: @MainActor (AppDelegate, URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let app = try AppDelegate(testing: Desktop(directory: root))
        try await test(app, root)
        // Menu items hold their target weakly.
        withExtendedLifetime(app) {}
    }

    private func rows(_ app: AppDelegate) throws -> [NSMenuItem] {
        let menu = NSMenu()
        app.addLayouts(to: menu, display: nil, target: nil)
        let title = "Zoner vid dragning · " + app.desktop.active.options.dragModifier.label
        let layout = menu.items.first { $0.title.hasPrefix("Layout · ") }?.submenu
        let gestures = layout?.items.first { $0.title == title }?.submenu
        return try #require(gestures).items
    }

    private func row(_ choice: ZoneModifier, in rows: [NSMenuItem]) throws -> NSMenuItem {
        let match = rows.first { $0.title == choice.label }
        return try #require(match)
    }

    private func send(_ item: NSMenuItem) throws {
        let action = try #require(item.action)
        let target = try #require(item.target as? AppDelegate)
        let sent = NSApplication.shared.sendAction(action, to: target, from: item)
        #expect(sent)
    }

    /// The menu action enqueues its work first, so it has finished when this later block runs.
    private func mainTurn() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @Test func everyChoiceIsLabelledAndPersists() async throws {
        try await withApp { app, root in
            #expect(app.desktop.active.options.dragModifier == .shift)
            for choice in [ZoneModifier.option, .shiftOption, .controlOption, .disabled, .shift] {
                let revision = app.desktop.revision
                try send(row(choice, in: rows(app)))
                await mainTurn()
                #expect(app.desktop.active.options.dragModifier == choice)
                #expect(app.desktop.revision == revision + 1)
                #expect(try Desktop(directory: root).active.options.dragModifier == choice)

                let updated = try rows(app)
                let titles = updated.map { $0.title }
                let checked = updated.filter { $0.state == .on }.map { $0.title }
                let tips = updated.map { $0.toolTip ?? "" }
                #expect(titles.sorted() == ["Alternativ", "Av", "Kontroll + Alternativ", "Skift", "Skift + Alternativ"])
                #expect(checked == [choice.label])
                #expect(tips == ZoneModifier.allCases.map { $0.guidance } && !tips.contains(""))
                #expect(updated.allSatisfy { $0.isEnabled })
            }
        }
    }

    @Test func staleRepeatedAndBlockedActionsChangeNothing() async throws {
        try await withApp { app, root in
            let stale = try rows(app)
            try send(row(.option, in: stale))
            try send(row(.disabled, in: stale)) // Queued before the first change is applied.
            await mainTurn()
            #expect(app.desktop.active.options.dragModifier == .option)
            let (book, revision) = (app.desktop.book, app.desktop.revision)

            try send(row(.shiftOption, in: stale))
            try send(row(.option, in: rows(app))) // Already selected.
            app.modal = true
            let blocked = try rows(app)
            #expect(blocked.count == 5 && blocked.allSatisfy { !$0.isEnabled })
            try send(row(.disabled, in: blocked))
            app.modal = false
            await mainTurn()
            #expect(app.desktop.book == book && app.desktop.revision == revision)
            #expect(try Desktop(directory: root).book == book)
        }
    }
}
#endif
