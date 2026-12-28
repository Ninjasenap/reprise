import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

/// Every panel and alert stays detached and hidden. Nothing here moves windows or stores a layout.
@MainActor
@Suite("Temporary grid review", .serialized)
struct TemporaryGridReviewTests {
    private let command = "Studio 26/37/37 i två rader"
    private let edgeTitle = "Visa flikarna i Edge"

    init() { _ = NSApplication.shared }

    private func makeBook() throws -> ProjectBook {
        try ProjectBook(names: ["Studio", "Studio 26/37/37 i två rader Extra"])
    }

    private func find<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
        let own = (root as? T).map { [$0] } ?? []
        return own + root.subviews.flatMap { find(type, in: $0) }
    }

    #if DEBUG
    @Test func searchKeepsTheFullCommandWithoutSavingALayout() throws {
        let palette = ProjectPalette()
        defer { palette.cancel() }
        let items = try makeBook().projects.map { DialItem(project: $0, apps: []) }
        var layouts: [LayoutCommand.Request] = []
        var selected: [String] = []
        let session = palette.prepareForTesting(items: items, layout: { layouts.append($0) },
                                                selected: { selected.append($0) })
        try #require(!session.panel.isVisible)
        let focused = session.panel.makeFirstResponder(session.field)
        try #require(focused)
        let editor = try #require(session.field.currentEditor() as? NSTextView)
        for character in command {
            editor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        #expect(session.field.stringValue == command)
        #expect(session.table.selectedRow == -1)
        let root = try #require(session.panel.contentView)
        let hint = "Engångslayout · 6 zoner i 2 rader"
        let footer = try #require(find(NSTextField.self, in: root).first { $0.stringValue.contains(hint) })
        #expect(!footer.isHidden)
        // Change just the detached table selection, without sending a desktop announcement.
        session.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        #expect(footer.stringValue.contains("Retur förhandsvisar arbetsytan"))
        #expect(!footer.stringValue.contains(hint))
        session.table.deselectAll(nil)
        #expect(footer.stringValue.contains(hint))
        #expect(!session.panel.isKeyWindow)
        #expect(selected.isEmpty && layouts.isEmpty)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(selected == [command])
        #expect(layouts.isEmpty)
        #expect(!session.panel.isVisible)
    }
    #endif

    @Test func reviewShowsSixZonesAndHonoursEveryAnswer() throws {
        let book = try makeBook()
        let choices = RecallChoice.choices(LocalRecall.candidates(command, in: book), in: book)
        try #require(choices.count == 1)
        let plan = choices[0].plan
        let project = try #require(book.projects.first { $0.name == "Studio" })
        #expect(plan.target == project.id)
        let template = try #require(plan.template)
        #expect(template.widths == [26, 37, 37])
        #expect(template.rows == 2)

        let resources = try ProjectResources(tabs: ["https://example.test/one"], chat: nil, document: nil)
        let review = RecallReview(
            project: project.name, apps: ["Testapp"],
            placement: RecallPlacement(project: project, display: nil, explicit: template),
            display: "Testskärm", area: CGSize(width: 1600, height: 1000), missing: false,
            options: RecallOptions(resources: resources, edgeTitle: edgeTitle, edgeAvailable: true),
            canArrange: true, summary: "Edge · https://example.test/one")
        let arrange = try #require(review.arrange)
        #expect(arrange.state == .on)

        let information = review.alert.informativeText
        let source = "Vald layout · 26/37/37 · 2 rader"
        #expect(choices[0].title.contains(source))
        #expect(information.contains(source))
        #expect(information.contains("Zon 1 till 6, rad för rad"))
        let accessory = try #require(review.alert.accessoryView)
        let diagrams = find(LayoutDiagram.self, in: accessory)
        try #require(diagrams.count == 1)
        let numbers = find(NSTextField.self, in: diagrams[0]).compactMap { Int($0.stringValue) }
        #expect(numbers.sorted() == Array(1...6))

        review.alert.layout()
        #expect(!review.alert.window.isVisible)
        let buttons = review.alert.buttons
        #expect(buttons.map(\.title) == ["Byt med mina val", "Avbryt", "Byt utan att öppna"])
        #expect(buttons.map(\.keyEquivalent) == ["", "\u{1b}", ""])
        #expect(review.alert.window.defaultButtonCell == nil)
        #expect(try review.selection(.alertSecondButtonReturn) == nil)

        let edge = try #require(find(NSButton.self, in: accessory).first { $0.title == edgeTitle })
        #expect(edge.state == .on)
        let selection = try review.selection(.alertFirstButtonReturn)
        let approved = try #require(selection)
        #expect(approved.layout == template)
        #expect(approved.resources == resources)

        // Skipping leaves every resource closed even when one was checked.
        let skipSelection = try review.selection(.alertThirdButtonReturn)
        let skipped = try #require(skipSelection)
        #expect(skipped.resources == .empty)
        #expect(skipped.layout == template)
    }
}
