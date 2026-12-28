#if DEBUG
import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
@Suite(.serialized)
struct ProjectPaletteEditorTests {
    private typealias Session = (field: NSTextField, table: NSTableView, panel: NSPanel)

    init() { _ = NSApplication.shared }

    private func makeItems() throws -> [DialItem] {
        try ProjectBook(names: ["Alphabet", "Beta", "Gamma"]).projects.map {
            DialItem(project: $0, apps: [])
        }
    }

    private func focus(_ session: Session) throws -> NSTextView {
        // Attach AppKit's field editor locally. The panel must never take desktop focus.
        try #require(!session.panel.isVisible)
        let focused = session.panel.makeFirstResponder(session.field)
        try #require(focused)
        let current = session.field.currentEditor() as? NSTextView
        let editor = try #require(current)
        #expect(editor.isFieldEditor)
        #expect(session.panel.firstResponder === editor)
        #expect(!session.panel.isKeyWindow)
        #expect(!session.panel.isVisible)
        return editor
    }

    private func type(_ text: String, into editor: NSTextView) {
        for character in text {
            editor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }

    private func labels(in view: NSView) -> [String] {
        if let label = view as? NSTextField { return [label.stringValue] }
        return view.subviews.flatMap { labels(in: $0) }
    }

    private func expectRows(_ names: [String], in table: NSTableView) throws {
        try #require(table.numberOfRows == names.count)
        for (row, name) in names.enumerated() {
            let view = table.view(atColumn: 0, row: row, makeIfNecessary: true)
            let cell = try #require(view)
            let texts = labels(in: cell)
            #expect(texts.contains(name))
        }
    }

    private func expectClosed(_ session: Session) {
        #expect(session.field.currentEditor() == nil)
        #expect(session.field.stringValue.isEmpty)
        #expect(session.table.numberOfRows == 0)
        #expect(!session.panel.isVisible)
    }

    @Test func typingRanksRowsAndArrowsChooseCommit() throws {
        let palette = ProjectPalette()
        defer { palette.cancel() }
        var selected: [String] = []
        let session = palette.prepareForTesting(items: try makeItems()) { selected.append($0) }
        let editor = try focus(session)
        try expectRows(["Alphabet", "Beta", "Gamma"], in: session.table)

        type("bet", into: editor)
        #expect(session.field.stringValue == "bet")
        try expectRows(["Beta", "Alphabet"], in: session.table)
        #expect(session.table.selectedRow == 0)

        editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(session.table.selectedRow == 1)
        editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(session.table.selectedRow == 1)
        editor.doCommand(by: #selector(NSResponder.moveUp(_:)))
        #expect(session.table.selectedRow == 0)
        editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
        #expect(session.panel.firstResponder === editor)
        editor.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        #expect(editor.string == "bet")
        #expect(session.table.selectedRow == 1)
        #expect(session.panel.firstResponder === editor)
        #expect(selected.isEmpty)

        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(selected == ["Alphabet"])
        expectClosed(session)
    }

    @Test func deletingTextRefiltersRows() throws {
        let palette = ProjectPalette()
        defer { palette.cancel() }
        let session = palette.prepareForTesting(items: try makeItems()) { _ in }
        let editor = try focus(session)

        type("gx", into: editor)
        #expect(session.table.numberOfRows == 0)
        #expect(session.table.selectedRow == -1)

        editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(session.field.stringValue == "g")
        try expectRows(["Gamma"], in: session.table)
        #expect(session.table.selectedRow == 0)

        editor.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(session.field.stringValue.isEmpty)
        try expectRows(["Alphabet", "Beta", "Gamma"], in: session.table)
        #expect(!session.panel.isVisible)
    }

    @Test func longerRequestCommitsTypedText() throws {
        let palette = ProjectPalette()
        defer { palette.cancel() }
        var selected: [String] = []
        let session = palette.prepareForTesting(items: try makeItems()) { selected.append($0) }
        let editor = try focus(session)

        type("visa Beta nu", into: editor)
        try expectRows(["Beta"], in: session.table)
        #expect(session.table.selectedRow == -1)
        editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(session.table.selectedRow == 0)
        editor.doCommand(by: #selector(NSResponder.moveUp(_:)))
        #expect(session.table.selectedRow == -1)

        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(selected == ["visa Beta nu"])
        expectClosed(session)
    }

    @Test func partialLongerProjectNameStillPreselectsBestMatch() throws {
        let palette = ProjectPalette()
        defer { palette.cancel() }
        let items = try ProjectBook(names: ["Studio", "Studio Nord"]).projects.map { DialItem(project: $0, apps: []) }
        var selected: [String] = []
        let session = palette.prepareForTesting(items: items) { selected.append($0) }
        let editor = try focus(session)
        type("studio n", into: editor)
        #expect(session.table.selectedRow == 0)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(selected == ["Studio Nord"])
    }

    @Test func layoutCommandIsNeverReplacedByALongerWorkspaceName() throws {
        let palette = ProjectPalette()
        defer { palette.cancel() }
        let items = try ProjectBook(names: ["Studio", "Studio 26/37/37 Extra", "Studio layout Fokus Extra"])
            .projects.map { DialItem(project: $0, apps: []) }
        for request in ["Studio 26/37/37", "Studio layout Fokus"] {
            var selected: [String] = []
            let session = palette.prepareForTesting(items: items) { selected.append($0) }
            let editor = try focus(session)
            type(request, into: editor)
            #expect(session.table.selectedRow == -1)
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            #expect(selected == [request])
            expectClosed(session)
        }
    }

    @Test func privatePasteboardReplacesSelectionAndFiltersImmediately() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try #require(board.setString("Gamma", forType: .string))
        let palette = ProjectPalette()
        defer { palette.cancel() }
        var choice: String?
        let session = palette.prepareForTesting(items: try makeItems()) { choice = $0 }
        let editor = try focus(session)
        type("other", into: editor)
        editor.selectAll(nil)
        try #require(editor.readSelection(from: board, type: .string))
        #expect(session.field.stringValue == "Gamma")
        try expectRows(["Gamma"], in: session.table)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(choice == "Gamma")
        expectClosed(session)
    }

    @Test func cancelAndReopenStartsClean() throws {
        let palette = ProjectPalette()
        defer { palette.cancel() }
        let items = try makeItems()
        var first: [String] = []
        var second: [String] = []

        let original = palette.prepareForTesting(items: items) { first.append($0) }
        let oldEditor = try focus(original)
        type("bet", into: oldEditor)
        oldEditor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        oldEditor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(first.isEmpty)
        expectClosed(original)

        let reopened = palette.prepareForTesting(items: items) { second.append($0) }
        #expect(reopened.panel === original.panel)
        let editor = try focus(reopened)
        #expect(editor.string.isEmpty)
        #expect(editor.selectedRange() == NSRange(location: 0, length: 0))
        #expect(reopened.field.stringValue.isEmpty)
        try expectRows(["Alphabet", "Beta", "Gamma"], in: reopened.table)
        #expect(reopened.table.selectedRow == 0)

        type("gam", into: editor)
        #expect(editor.string == "gam")
        try expectRows(["Gamma"], in: reopened.table)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(first.isEmpty)
        #expect(second == ["Gamma"])
        expectClosed(reopened)
    }
}
#endif
