#if DEBUG
import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
@Suite(.serialized)
struct QuickPaletteTests {
    private typealias Session = (field: NSTextField, table: NSTableView, panel: NSPanel)
    private final class Recorder {
        var grids: [ZoneTemplate] = []
        var saves: [LayoutCommand.Request] = []
        var recalls: [String] = []
        var isEmpty: Bool { grids.isEmpty && saves.isEmpty && recalls.isEmpty }
    }

    private let palette: ProjectPalette
    private let recorder = Recorder()

    init() {
        _ = NSApplication.shared
        palette = ProjectPalette()
    }

    private func items(_ names: [String]) throws -> [DialItem] {
        try ProjectBook(names: names).projects.map { DialItem(project: $0, apps: []) }
    }

    private func prepare(_ query: String, names: [String] = ["Studio", "2026"]) throws -> Session {
        let recorder = recorder
        return palette.prepareForTesting(
            items: try items(names), initial: query,
            temporary: { recorder.grids.append($0) },
            layout: { recorder.saves.append($0) },
            selected: { recorder.recalls.append($0) })
    }

    /// Drive the delegate with a detached text view. Never attach a field editor or order in the panel.
    private func send(_ session: Session, _ selector: Selector = #selector(NSResponder.insertNewline(_:))) {
        #expect(!session.panel.isVisible && !session.panel.isKeyWindow)
        #expect(session.field.currentEditor() == nil)
        let handled = palette.control(session.field, textView: NSTextView(), doCommandBy: selector)
        #expect(handled)
        #expect(!session.panel.isVisible && !session.panel.isKeyWindow)
        #expect(session.field.currentEditor() == nil)
    }

    @Test(arguments: [("26/37/37", 1), ("26, 37, 37 i två rader", 2), ("26 % / 37 % / 37 %", 1)])
    func bareGridOnlyPreviewsOnce(query: String, rows: Int) throws {
        let session = try prepare(query)
        #expect(session.table.selectedRow == -1)
        send(session)
        let expected = try ZoneTemplate(name: "26/37/37", widths: [26, 37, 37], rows: rows)
        #expect(recorder.grids == [expected])
        #expect(recorder.saves.isEmpty && recorder.recalls.isEmpty)
        #expect(session.field.stringValue.isEmpty && session.table.numberOfRows == 0)
    }

    @Test(arguments: ["26/37/38", "26, 37, 36 i två rader"])
    func invalidTotalStaysEditableEvenWithMatchingWorkspace(query: String) throws {
        let session = try prepare(query, names: [query + " Extra", "Studio"])
        try #require(session.table.numberOfRows == 1 && session.table.selectedRow == -1)
        send(session)
        #expect(recorder.isEmpty)
        #expect(session.field.isEditable && session.field.stringValue == query)
        #expect(session.table.selectedRow == -1)
        session.field.stringValue = "26/37/37"
        palette.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: session.field))
        send(session)
        #expect(recorder.grids.map(\.widths) == [[26, 37, 37]])
        #expect(recorder.saves.isEmpty && recorder.recalls.isEmpty)
    }

    @Test(arguments: ["26/37/37", "26/37/38"])
    func escapeDiscardsGridWithoutCallbacks(query: String) throws {
        let session = try prepare(query)
        send(session, #selector(NSResponder.cancelOperation(_:)))
        #expect(recorder.isEmpty)
        #expect(session.field.stringValue.isEmpty && session.table.numberOfRows == 0)
    }

    @Test func callbackCanImmediatelyOpenAnotherSessionWithoutLeakingTheTemporaryHandler() throws {
        let palette = palette
        let recorder = recorder
        let name = "26/37/37"
        let choices = try items([name, "Studio"])
        var reopened: Session?
        let first = palette.prepareForTesting(
            items: choices, initial: name,
            temporary: { grid in
                recorder.grids.append(grid)
                reopened = palette.prepareForTesting(items: choices, initial: name) { recorder.recalls.append($0) }
            },
            selected: { _ in Issue.record("The first session must send only its grid") })
        #expect(first.table.selectedRow == -1)
        send(first)
        let second = try #require(reopened)
        #expect(second.field.stringValue == name && second.table.selectedRow == 0)
        #expect(recorder.grids.count == 1 && recorder.recalls.isEmpty)
        send(second)
        #expect(recorder.grids.count == 1 && recorder.recalls == [name])
    }

    @Test(arguments: ["26/37/37", "26/37/38"])
    func explicitSelectionRecallsTheLiteralWorkspace(name: String) throws {
        let session = try prepare(name, names: [name, "Studio"])
        try #require(session.table.numberOfRows == 1 && session.table.selectedRow == -1)
        session.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        try #require(session.table.selectedRow == 0)
        send(session)
        #expect(recorder.recalls == [name])
        #expect(recorder.grids.isEmpty && recorder.saves.isEmpty)
    }

    @Test(arguments: [
        ("Spara layout", LayoutCommand.Target.workspace), ("Spara layout här", .display), ("Spara mall", .saved)
    ])
    func saveCommandsRetainTheirOwnTargets(prefix: String, target: LayoutCommand.Target) throws {
        let session = try prepare(prefix + " 26/37/37 som Plan")
        send(session)
        let grid = try ZoneTemplate(name: "Plan", widths: [26, 37, 37], rows: 1)
        #expect(recorder.saves == [LayoutCommand.Request(template: grid, target: target)])
        #expect(recorder.grids.isEmpty && recorder.recalls.isEmpty)
    }

    @Test(arguments: [
        ("stu", "Studio"), ("Studio 26/37/37 i två rader", "Studio 26/37/37 i två rader"),
        ("2026 26/37/37", "2026 26/37/37")
    ])
    func recallAndProjectSpecificGridsStayOnTheRecallPath(query: String, expected: String) throws {
        let session = try prepare(query)
        send(session)
        #expect(recorder.recalls == [expected])
        #expect(recorder.grids.isEmpty && recorder.saves.isEmpty)
    }
}
#endif
