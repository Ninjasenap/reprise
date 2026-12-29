#if DEBUG
import AppKit
import RepriseCore
@testable import RepriseApp
import Testing

/// Uses detached menus and alerts with a synthetic catalogue in a temporary directory.
@MainActor
struct LearningCommandsTests {
    private let display = UUID()
    private let roles = [UUID(), UUID(), UUID()]
    private let visits = [[25, 38, 37], [27, 36, 37], [26, 37, 37]]

    private func withApp(_ test: @MainActor (AppDelegate, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = NSApplication.shared
        let app = try AppDelegate(testing: Desktop(directory: root))
        try test(app, root)
        withExtendedLifetime(app) {}
    }

    private func learned() throws -> ProjectOptions {
        var options = ProjectOptions.empty
        options.learning = true
        for widths in visits {
            try options.history.record(display: display, roles: roles, visit: UUID(), widths: widths)
        }
        return options
    }

    /// Three scopes, so the middle entry has a neighbour on each side.
    private func seed(_ app: AppDelegate) throws -> ZoneLearning.Entry {
        var options = try learned()
        try options.history.record(display: display, roles: Array(roles.reversed()), visit: UUID(), widths: [40, 30, 30])
        try options.history.record(display: UUID(), roles: roles, visit: UUID(), widths: [30, 30, 40])
        let seeded = options
        let id = app.desktop.active.id
        try app.desktop.configure(id) { $0 = seeded }
        let entries = app.desktop.active.options.history.entries
        try #require(entries.count == 3)
        return entries[1]
    }

    private func suggestion(in options: ProjectOptions) throws -> Desktop.Suggestion {
        let layout = try #require(options.history.suggestion(display: display, roles: roles))
        return Desktop.Suggestion(project: UUID(), display: display, roles: roles, layout: layout)
    }

    @Test func theMenuIsSilentWithoutASuggestion() throws {
        try withApp { app, _ in
            _ = try seed(app)
            let menu = NSMenu()
            app.addLearningSuggestion(to: menu, display: nil)
            #expect(menu.items.isEmpty)
        }
    }

    @Test func forgettingPersistsOnlyTheTargetAndRejectsReplay() throws {
        try withApp { app, root in
            let entry = try seed(app)
            let scope = AppDelegate.LearningContext(app)
            var expected = app.desktop.active.options
            let removed = expected.history.forget(entry)
            #expect(removed && expected.history.entries.count == 2)

            app.modal = true
            #expect(throws: Desktop.Problem.self) { try scope.forget(entry, in: app) }
            app.modal = false
            try scope.forget(entry, in: app)
            #expect(app.desktop.active.options == expected)
            #expect(try Desktop(directory: root).active.options == expected)

            let (book, revision) = (app.desktop.book, app.desktop.revision)
            let fresh = AppDelegate.LearningContext(app)
            #expect(throws: Desktop.Problem.self) { try scope.forget(entry, in: app) }
            #expect(throws: Desktop.Problem.self) { try fresh.forget(entry, in: app) }
            #expect(app.desktop.book == book && app.desktop.revision == revision)
        }
    }

    @Test func separateDesktopEditInvalidatesForgetting() throws {
        try withApp { app, root in
            let entry = try seed(app)
            let scope = AppDelegate.LearningContext(app)
            let other = try Desktop(directory: root)
            try other.configure(scope.project) { $0.highContrast = true }
            #expect(throws: Desktop.Problem.changed) { try scope.forget(entry, in: app) }
            let stored = try Desktop(directory: root).active.options
            #expect(stored == other.active.options)
            #expect(stored.highContrast && stored.history.entries.contains(entry))
        }
    }

    @Test(arguments: [false, true])
    func reviewIsExplicitAndDescribesTheChange(overrides: Bool) throws {
        _ = NSApplication.shared
        let custom = try ZoneTemplate(name: "Egen", widths: [40, 60], rows: 2)
        let previous: ZoneTemplate = overrides ? custom : .preset(.thirds)
        let alert = LearnedLayoutReview.alert(
            project: "Studio", display: "Testskärm", previous: previous,
            replacement: try suggestion(in: learned()).layout, overridesDisplay: overrides,
            widths: visits, area: CGSize(width: 5120, height: 1415))
        alert.layout()
        let style: NSAlert.Style = overrides ? .warning : .informational
        try #require(alert.buttons.count == 2)
        #expect(!alert.window.isVisible && alert.window.defaultButtonCell == nil)
        #expect(alert.alertStyle == style && alert.accessoryView is LayoutDiagram)
        #expect(alert.buttons[0].title == (overrides ? "Ersätt skärmens layout" : "Använd på skärmen"))
        #expect(alert.buttons[0].keyEquivalent.isEmpty && alert.buttons[0].hasDestructiveAction == overrides)
        #expect(alert.buttons[1].title == "Avbryt" && alert.buttons[1].keyEquivalent == "\u{1b}")
        #expect(alert.window.initialFirstResponder === alert.buttons[1])
        let text = alert.informativeText
        for part in ["Studio", "Testskärm", "3 besök", "25/38/37, 27/36/37, 26/37/37", "Inga fönster flyttas"] {
            #expect(text.contains(part))
        }
        #expect(text.contains("Skriver över skärmens egen layout") == overrides)
        #expect(text.contains("40/60 · 2 rader") == overrides)
        #expect(text.contains("tre lika breda kolumner") == !overrides)
    }

    @Test func resolvingChangesOnlyTheDisplayAndDismissal() throws {
        var options = try learned()
        let proposal = try suggestion(in: options)
        #expect(proposal.layout.widths == [26, 37, 37])
        let other = try ZoneTemplate(name: "Annan", widths: [65, 35], rows: 1)
        let colliding = try ZoneTemplate(name: proposal.layout.name, widths: [40, 60], rows: 1)
        options.custom = other
        options.byDisplay[UUID().uuidString] = other
        options.saved = try [colliding] + (1...11).map {
            try ZoneTemplate(name: "Plan \($0)", widths: [40, 60], rows: 1)
        }
        try options.validate()

        var expected = options
        expected.history.dismiss(display: display, roles: roles)
        #expect(try proposal.applying(to: options, accept: false) == expected)
        expected.byDisplay[display.uuidString] = proposal.layout
        #expect(try proposal.applying(to: options, accept: true) == expected)
    }

    @Test(arguments: [false, true])
    func staleProposalsAreRejected(accept: Bool) throws {
        let options = try learned()
        let proposal = try suggestion(in: options)
        var changed = options
        try changed.history.record(display: display, roles: roles, visit: UUID(), widths: [27, 37, 36])
        var disabled = options
        disabled.learning = false
        disabled.history = options.history // Exercise the consent guard, not just missing history.
        var suppressed = options
        suppressed.history.dismiss(display: display, roles: roles)
        for stale in [changed, disabled, suppressed] {
            #expect(throws: Desktop.Problem.self) { try proposal.applying(to: stale, accept: accept) }
        }
    }

    @Test func ninthDisplayIsRejectedButAnExistingOneCanBeReplaced() throws {
        var options = try learned()
        let proposal = try suggestion(in: options)
        for _ in 1...7 { options.byDisplay[UUID().uuidString] = .preset(.halves) }
        var existing = options
        existing.byDisplay[display.uuidString] = .preset(.halves)
        options.byDisplay[UUID().uuidString] = .preset(.halves)
        let full = options
        #expect(throws: (any Error).self) { try proposal.applying(to: full, accept: true) }
        let replaced = try proposal.applying(to: existing, accept: true)
        #expect(replaced.byDisplay.count == 8 && replaced.byDisplay[display.uuidString] == proposal.layout)
    }
}
#endif
