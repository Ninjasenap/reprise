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
            DialItem(project: $0)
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
        let items = try ProjectBook(names: ["Studio", "Studio Nord"]).projects.map { DialItem(project: $0) }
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
            .projects.map { DialItem(project: $0) }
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

extension ProjectPaletteEditorTests {
    private func fields(in view: NSView) -> [NSTextField] {
        if let field = view as? NSTextField { return [field] }
        return view.subviews.flatMap { fields(in: $0) }
    }

    private func replace(with text: String, in editor: NSTextView) {
        editor.selectAll(nil)
        type(text, into: editor)
    }

    /// Return is never pressed here, since it only beeps when nothing matches.
    @Test func theNoMatchTextIsShownOnlyWhenNothingMatchesAndIsNotCutOff() throws {
        let palette = ProjectPalette()
        defer { palette.cancel() }
        let session = palette.prepareForTesting(items: try makeItems()) { _ in }
        let editor = try focus(session)
        let root = try #require(session.panel.contentView)
        let found = fields(in: root).filter { $0.stringValue == ProjectPalette.noMatch }
        try #require(found.count == 1)
        let notice = found[0]
        #expect(notice.isHidden)

        // A part from the middle of a name is enough.
        type("phab", into: editor)
        try expectRows(["Alphabet"], in: session.table)
        #expect(notice.isHidden)

        // A longer request with only a part of the name finds nothing.
        replace(with: "visa alph nu", in: editor)
        #expect(session.field.stringValue == "visa alph nu")
        #expect(session.table.numberOfRows == 0)
        #expect(!notice.isHidden && notice.stringValue == ProjectPalette.noMatch)
        #expect(fields(in: root).contains { $0.stringValue.hasPrefix("Prova ett annat namn") })

        // The whole text has room at the panel's ordinary width.
        root.layoutSubtreeIfNeeded()
        #expect(session.panel.frame.width == 620)
        #expect(notice.frame.width >= notice.intrinsicContentSize.width - 0.5)
        #expect(notice.intrinsicContentSize.width <= 580)

        // The same request with the whole name finds the workspace.
        replace(with: "visa alphabet nu", in: editor)
        try expectRows(["Alphabet"], in: session.table)
        #expect(notice.isHidden)

        // Something that is in no name finds nothing either.
        replace(with: "zz", in: editor)
        #expect(session.table.numberOfRows == 0)
        #expect(!notice.isHidden && notice.stringValue == ProjectPalette.noMatch)
    }

    @Test func unsupportedRowsLeaveInputEditableAndExplainTheLimit() throws {
        let palette = ProjectPalette()
        defer { palette.cancel() }
        var responses = 0
        let session = palette.prepareForTesting(items: try makeItems(), layout: { _ in responses += 1 },
                                                selected: { _ in responses += 1 })
        let editor = try focus(session)
        let unsupported = "Spara layout 26/37/37 i tre rader"
        type(unsupported, into: editor)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(responses == 0)
        #expect(editor.string == unsupported)
        let root = try #require(session.panel.contentView)
        #expect(labels(in: root).contains { $0.contains("1 eller 2 rader") })
    }

    @Test func layoutCommandCommitsOnceAfterClosingAndPreservesCase() throws {
        let palette = ProjectPalette()
        defer { palette.cancel() }
        let items = try ProjectBook(names: ["Planering Å", "Kvartal"]).projects.map { DialItem(project: $0) }
        let cases: [(request: String, name: String, columns: Int, rows: Int)] = [
            ("Spara layout 26/37/37 i två rader som Planering Å", "Planering Å", 3, 2),
            ("Skapa layout 50/50 som Kvartal", "Kvartal", 2, 1),
            ("Spara mall 26/37/37 i två rader som Skrivrum", "Skrivrum", 3, 2),
            ("Spara layout här 26/37/37 som Skärm Å", "Skärm Å", 3, 1)
        ]
        for example in cases {
            var selected: [String] = []
            var layouts: [ZoneTemplate] = []
            var current: Session?
            let session = palette.prepareForTesting(items: items, layout: { request in
                // The session must already be torn down when the callback runs.
                if let current { self.expectClosed(current) } else { Issue.record("Layout committed before Return") }
                #expect(request.currentDisplay == example.request.contains(" här "))
                #expect(request.saveOnly == example.request.contains(" mall "))
                layouts.append(request.template)
            }, selected: { selected.append($0) })
            current = session
            let editor = try focus(session)
            type(example.request, into: editor)
            #expect(session.field.stringValue == example.request)
            let scope = example.request.contains(" mall ") ? "Bara listan med sparade layouter"
                : (example.request.contains(" här ") ? "Endast den här skärmen" : "Arbetsytans standard")
            let root = try #require(session.panel.contentView)
            #expect(labels(in: root).contains { $0.contains(scope) })
            #expect(session.table.selectedRow == -1)
            #expect(layouts.isEmpty)

            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            try #require(layouts.count == 1)
            #expect(layouts[0].name == example.name)
            #expect(layouts[0].widths.count == example.columns)
            #expect(layouts[0].rows == example.rows)
            #expect(selected.isEmpty)
            expectClosed(session)
        }
    }

    @Test func malformedLayoutCommandStaysEditableUntilCorrected() throws {
        let palette = ProjectPalette()
        defer { palette.cancel() }
        let items = try ProjectBook(names: ["Planering"]).projects.map { DialItem(project: $0) }
        var selected: [String] = []
        var layouts: [ZoneTemplate] = []
        let session = palette.prepareForTesting(items: items, layout: { layouts.append($0.template) },
                                                selected: { selected.append($0) })
        let editor = try focus(session)
        let malformed = "Spara layout 26/37/30 som Planering"
        type(malformed, into: editor)
        #expect(session.table.selectedRow == -1)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(selected.isEmpty)
        #expect(layouts.isEmpty)
        #expect(session.field.stringValue == malformed)
        #expect(session.field.currentEditor() === editor)

        editor.selectAll(nil)
        type("Spara layout 26/37/37 som Planering", into: editor)
        #expect(session.table.selectedRow == -1)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(layouts.map { $0.name } == ["Planering"])
        #expect(selected.isEmpty)
        expectClosed(session)
    }

    @Test func arrowSelectionWinsOverLayoutCommandAndReopenIsClean() throws {
        let palette = ProjectPalette()
        defer { palette.cancel() }
        let name = "Spara layout 26/37/37"
        let items = try ProjectBook(names: [name, "Beta"]).projects.map { DialItem(project: $0) }
        var stale = 0
        let original = palette.prepareForTesting(items: items, layout: { _ in stale += 1 }, selected: { _ in stale += 1 })
        let oldEditor = try focus(original)
        type("Spara layout 26/37/37 som Utkast", into: oldEditor)
        oldEditor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        expectClosed(original)

        var selected: [String] = []
        var layouts: [ZoneTemplate] = []
        let reopened = palette.prepareForTesting(items: items, layout: { layouts.append($0.template) },
                                                 selected: { selected.append($0) })
        let editor = try focus(reopened)
        #expect(editor.string.isEmpty)
        try expectRows([name, "Beta"], in: reopened.table)
        #expect(reopened.table.selectedRow == 0)

        type(name, into: editor)
        #expect(reopened.table.selectedRow == -1)
        editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        #expect(reopened.table.selectedRow == 0)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(selected == [name])
        #expect(layouts.isEmpty)
        #expect(stale == 0)
        expectClosed(reopened)
    }
}
#endif
