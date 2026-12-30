#if DEBUG
import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

/// Search switches at once when a review would have nothing to show. The panel stays detached and hidden, and
/// nothing here switches, opens or arranges anything.
@MainActor
@Suite("Search switch", .serialized)
struct SearchSwitchTests {
    init() { _ = NSApplication.shared }

    private func makeBook() throws -> ProjectBook {
        var book = try ProjectBook(names: ["Studio", "Atlas", "Arkiv", "Arkiv halvor"])
        var options = ProjectOptions.empty
        options.resources = try ProjectResources(tabs: ["https://example.test/one"], chat: nil, document: nil)
        try book.setOptions(options, for: book.projects[1].id)
        return book
    }

    private func direct(_ request: String, in book: ProjectBook) -> UUID? {
        RecallReview.direct(LocalRecall.candidates(request, in: book), projects: book.projects, active: book.active)
    }

    @Test func onlyAPlainSwitchToAnotherWorkspaceSkipsTheReview() throws {
        let book = try makeBook()
        let ids = book.projects.map(\.id)
        try #require(book.active == ids[0])
        // Another workspace with nothing saved: nothing to open, nothing to arrange.
        #expect(direct("Arkiv", in: book) == ids[2])
        #expect(direct("  arkiv ", in: book) == ids[2])
        #expect(direct("Ta fram fönster för att jag ska kunna jobba med Arkiv", in: book) == ids[2])
        // Saved resources are reviewed, with or without window control.
        #expect(direct("Atlas", in: book) == nil)
        // A layout would arrange windows.
        #expect(direct("Arkiv tredjedelar", in: book) == nil)
        #expect(direct("Arkiv 26/37/37", in: book) == nil)
        // Two readings are settled first: the workspace of that name, or Arkiv in halves.
        #expect(LocalRecall.candidates("Arkiv halvor", in: book).count == 2)
        #expect(direct("Arkiv halvor", in: book) == nil)
        // The workspace in view has nothing to switch to, and its review is where its windows are arranged.
        #expect(direct("Studio", in: book) == nil)
        #expect(direct("Okänd", in: book) == nil && direct("", in: book) == nil)
        // A reading of a workspace that is gone switches nowhere.
        let gone = [LocalRecall.forProject(ids[2], in: book)].compactMap { $0 }
        #expect(RecallReview.direct(gone, projects: Array(book.projects.prefix(2)), active: book.active) == nil)
        #expect(RecallReview.direct(gone, projects: book.projects, active: nil) == ids[2])
        #expect(RecallReview.direct(gone, projects: book.projects, active: ids[2]) == nil)
    }

    private func footer(of session: (field: NSTextField, table: NSTableView, panel: NSPanel)) throws -> NSTextField {
        // The last label of the panel itself. The search field is editable, and the rows have labels of their own.
        let root = try #require(session.panel.contentView)
        return try #require(root.subviews.compactMap { $0 as? NSTextField }.last { !$0.isEditable })
    }

    @Test func theFooterSaysWhatReturnDoesAndReturnSendsThatRequest() throws {
        let book = try makeBook()
        let palette = ProjectPalette()
        defer { palette.cancel() }
        var asked: [String] = [], selected: [String] = []
        let session = palette.prepareForTesting(
            items: book.projects.map { DialItem(project: $0, snapshot: true) },
            direct: { asked.append($0); return self.direct($0, in: book) != nil },
            selected: { selected.append($0) })
        try #require(!session.panel.isVisible)
        let footer = try footer(of: session)
        // The first row is the workspace in view.
        #expect(session.table.selectedRow == 0 && asked.last == "Studio")
        #expect(footer.stringValue.hasPrefix(ProjectPalette.previewsWorkspace))
        session.table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        #expect(asked.last == "Atlas" && footer.stringValue.hasPrefix(ProjectPalette.previewsWorkspace))
        session.table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        #expect(asked.last == "Arkiv")
        #expect(footer.stringValue == "Retur byter arbetsyta  ·  Pil upp och ned väljer  ·  Esc stänger")
        session.table.selectRowIndexes(IndexSet(integer: 3), byExtendingSelection: false)
        #expect(asked.last == "Arkiv halvor" && footer.stringValue.hasPrefix(ProjectPalette.previewsWorkspace))

        // Return sends on exactly the request that the footer asked about.
        session.table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        let handled = palette.control(session.field, textView: NSTextView(),
                                      doCommandBy: #selector(NSResponder.insertNewline(_:)))
        #expect(handled && selected == ["Arkiv"] && asked.last == "Arkiv")
        #expect(!session.panel.isVisible)
    }

    @Test func aTypedRequestIsJudgedAsAWhole() throws {
        let book = try makeBook()
        let palette = ProjectPalette()
        defer { palette.cancel() }
        var selected: [String] = []
        func open(_ text: String) throws -> NSTextField {
            let session = palette.prepareForTesting(
                items: book.projects.map { DialItem(project: $0, snapshot: true) }, initial: text,
                direct: { self.direct($0, in: book) != nil }, selected: { selected.append($0) })
            #expect(session.table.selectedRow == -1)
            return try footer(of: session)
        }
        let phrase = "Ta fram fönster för att jag ska kunna jobba med "
        #expect(try open(phrase + "Arkiv").stringValue.hasPrefix(ProjectPalette.switches))
        #expect(try open(phrase + "Atlas").stringValue.hasPrefix(ProjectPalette.previewsRequest))
        #expect(try open(phrase + "Studio").stringValue.hasPrefix(ProjectPalette.previewsRequest))
        // A layout keeps its own footer and its review.
        #expect(try open("Arkiv 26/37/37").stringValue.hasPrefix("Engångslayout"))
        #expect(selected.isEmpty)
    }

    @Test func withoutTheQuestionEveryRequestIsReviewed() throws {
        let book = try makeBook()
        let palette = ProjectPalette()
        defer { palette.cancel() }
        let session = palette.prepareForTesting(items: book.projects.map { DialItem(project: $0) }) { _ in }
        let footer = try footer(of: session)
        for row in 0..<4 {
            session.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            #expect(footer.stringValue.hasPrefix(ProjectPalette.previewsWorkspace))
        }
    }
}
#endif
