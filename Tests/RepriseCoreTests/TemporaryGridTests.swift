import Foundation
import Testing
@testable import RepriseCore

@Suite struct TemporaryGridTests {
    private let command = "Studio 26/37/37 i två rader"

    @Test(arguments: [
        ("26/37/37 i två rader", 2), ("26/37/37 i 2 rader", 2),
        ("26, 37, 37 i två rader", 2), ("26/37/37 I TVÅ RADER", 2),
        ("26/37/37 i en rad", 1), ("26, 37, 37 i 1 rad", 1), ("26 / 37 / 37 i tva\u{30A} rader", 2),
    ])
    func parsesSuffix(suffix: String, rows: Int) throws {
        let template = try #require(LayoutCommand.temporary(suffix))
        #expect(template.name == "26/37/37")
        #expect(template.widths == [26, 37, 37])
        #expect(template.rows == rows)
        let book = try ProjectBook(names: ["Other", "Studio"])
        let recall = try #require(LocalRecall.parse("Studio \(suffix)", in: book))
        #expect(recall.target == book.projects[1].id)
        #expect(recall.template == template)
    }

    @Test(arguments: [
        "26/37/37 i", "26/37/37 i två", "26/37 i två rader", "26/37/38 i två rader",
        "26/x/37 i två rader", "26/37/37 i 0 rader", "26/37,37 i 2 rader", "26/37/37 i en rader",
        "26/37/37 i två rad", "26/37/37 i 3 rader", "26/37/37i två rader", "26/37/37 i två rader extra",
        "26/37/37 i 2 rader i 1 rad", "26/37/37\ni två rader", "26/37/37 i två rader som Desk",
        "26/37/37 som Desk", "26/37/37 i 2 rader som",
    ])
    func rejectsInvalidSuffix(suffix: String) throws {
        let book = try ProjectBook(names: ["Other", "Studio"])
        #expect(LayoutCommand.temporary(suffix) == nil)
        #expect(LocalRecall.candidates("Studio \(suffix)", in: book).isEmpty)
    }

    @Test func onlySaveCommandsTakeNames() {
        #expect(LayoutCommand.temporary("") == nil)
        #expect(LayoutCommand.temporary("26/37/37 i två rader som Desk") == nil)
        #expect(LayoutCommand.parse("Spara layout 26/37/37 i två rader som Desk")?.name == "Desk")
        #expect(LayoutCommand.parse("Spara layout 26/37/37 i två rader")?.name == "26/37/37 · 2")
    }

    @Test func framesAreRowMajorFromUpperLeft() throws {
        let template = try #require(LayoutCommand.temporary("26/37/37 i två rader"))
        // AppKit's origin is lower left, so the top row starts at y=720.
        let expected = [CGFloat(720), 0].flatMap { y in
            [CGRect(x: 0, y: y, width: 1331, height: 720),
             CGRect(x: 1331, y: y, width: 1895, height: 720),
             CGRect(x: 3226, y: y, width: 1894, height: 720)]
        }
        #expect(template.frames(in: CGRect(x: 0, y: 0, width: 5120, height: 1440)) == expected)
    }

    @Test(arguments: [
        "Studio 26/37/37 i två rader", "STUDIO 26/37/37 I TVÅ RADER",
        "Ta fram fönster för att jag ska kunna jobba med projekt Studio 26/37/37 i 2 rader",
    ])
    func recallsWithoutMutation(input: String) throws {
        let book = try ProjectBook(names: ["Other", "Studio"])
        let before = book
        let recall = try #require(LocalRecall.parse(input, in: book))
        #expect(recall.target == book.projects[1].id)
        #expect(recall.template == LayoutCommand.temporary("26/37/37 i två rader"))
        #expect(book == before)
    }

    @Test func onlySingleRowFocusRatiosUseThePreset() throws {
        let book = try ProjectBook(names: ["Studio"])
        let single = try #require(LocalRecall.parse("Studio 30/40/30 i en rad", in: book))
        #expect(single.layout == .focus)
        let double = try #require(LocalRecall.parse("Studio 30/40/30 i två rader", in: book))
        #expect(double.layout == nil)
        let rect = CGRect(x: 0, y: 0, width: 5120, height: 1440)
        let template = try #require(double.template)
        #expect(template.name == "30/40/30")
        #expect(template.frames(in: rect).count == 6)
    }

    @Test func savedNameStaysDistinctFromTemporarySyntax() throws {
        var book = try ProjectBook(names: ["Studio"])
        let saved = try ZoneTemplate(name: "26/37/37 i två rader", widths: [60, 40], rows: 1)
        var options = ProjectOptions.empty
        options.saved = [saved]
        try book.setOptions(options, for: book.active)
        let before = book
        let named = try #require(LocalRecall.parse("Studio layout 26/37/37 i två rader", in: book))
        let temporary = try #require(LocalRecall.parse(command, in: book))
        #expect(named.template == saved)
        #expect(temporary.template == LayoutCommand.temporary("26/37/37 i två rader"))
        #expect(book == before)
    }

    @Test(arguments: [false, true])
    func literalNameCollisionIsAmbiguous(literalFirst: Bool) throws {
        let names = literalFirst ? [command, "Studio"] : ["Studio", command]
        let book = try ProjectBook(names: names)
        let grid = try ZoneTemplate(name: "26/37/37", widths: [26, 37, 37], rows: 2)
        #expect(LocalRecall.parse(command, in: book) == nil)
        let candidates = LocalRecall.candidates(command, in: book)
        #expect(candidates.map(\.target) == book.projects.map(\.id))
        #expect(candidates.map(\.template) == names.map { $0 == "Studio" ? grid : nil })
    }

    @Test func exactLiteralNameMatchesAlone() throws {
        let book = try ProjectBook(names: ["Other", command])
        let recall = try #require(LocalRecall.parse(command, in: book))
        #expect(recall.target == book.projects[1].id)
        #expect(recall.template == nil)
    }

    @Test func longerNameCannotCaptureCommand() throws {
        let book = try ProjectBook(names: ["\(command) Nord", "Studio"])
        let recall = try #require(LocalRecall.parse(command, in: book))
        #expect(recall.target == book.projects[1].id)
        #expect(LocalRecall.interpret(command, projects: book.projects).preserve)
        let longer = try #require(LocalRecall.parse("\(command) Nord", in: book))
        #expect(longer.target == book.projects[0].id)
        #expect(longer.template == nil)
        // An unfinished grid must not auto-select the longer project.
        let partial = "Studio 26/37/37 i två"
        #expect(LocalRecall.parse(partial, in: book) == nil)
        #expect(LocalRecall.interpret(partial, projects: book.projects).preserve)
    }
}
