import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@Suite struct ConfigurationGeometryTests {
    private let screen = UUID()
    private let side = UUID()

    /// Alpha has a 60/40 default and, optionally, a 26/37/37 override on the current screen.
    private func makeBook(override: Bool = false) throws -> ProjectBook {
        var book = try ProjectBook(names: ["Alpha", "Beta"])
        var options = book.projects[0].options
        try options.setTemplate(ZoneTemplate(name: "Default", widths: [60, 40], rows: 1))
        if override {
            try options.setTemplate(
                ZoneTemplate(name: "Own", widths: [26, 37, 37], rows: 1), display: screen.uuidString)
        }
        try book.setOptions(options, for: book.active)
        var neighbor = book.projects[1].options
        try neighbor.setTemplate(ZoneTemplate(name: "Private", widths: [41, 59], rows: 1), display: screen.uuidString)
        try book.setOptions(neighbor, for: book.projects[1].id)
        return book
    }

    private func zones(
        _ id: UUID, _ name: String, _ widths: String = "26/37/37", display: String? = "current"
    ) -> String {
        let field = display.map { #","display":"\#($0)""# } ?? ""
        return #"{"op":"zones","id":"\#(id)","name":"\#(name)","widths":"\#(widths)","rows":"1"\#(field)}"#
    }

    private func clear(_ id: UUID) -> String {
        #"{"op":"clearZones","id":"\#(id)","display":"current"}"#
    }

    private func rename(_ id: UUID, _ name: String) -> String {
        #"{"op":"rename","id":"\#(id)","name":"\#(name)"}"#
    }

    private func preview(
        _ book: ProjectBook, only project: UUID? = nil, _ changes: String...
    ) throws -> ConfigurationProposal {
        let data = Data(
            #"{"version":1,"revision":7,"changes":[\#(changes.joined(separator: ","))]}"#.utf8)
        if let project {
            return try .preview(data, in: book, revision: 7, only: project, currentDisplay: screen)
        }
        return try .preview(data, in: book, revision: 7, currentDisplay: screen)
    }

    private func geometry(_ proposal: ConfigurationProposal, on display: UUID? = nil) -> ConfigurationGeometry? {
        ConfigurationGeometry(proposal: proposal, display: display ?? screen, name: "Studio")
    }

    @Test func displayOverrideHidesChangedDefault() throws {
        let book = try makeBook(override: true)
        let proposal = try preview(book, zones(book.active, "Wide", "50/50", display: nil))
        let result = try #require(geometry(proposal))
        #expect(proposal.boundDisplay == nil)
        #expect(result.summary.contains("Resultat på \"Studio\""))
        #expect(result.summary.contains("Sparad för skärmen · Own · 26/37/37"))
        #expect(result.summary.contains("Skärmens egen layout gäller fortfarande."))
        #expect(!result.summary.contains("50/50"))
        let diagram = try #require(result.diagram)
        #expect(diagram.name == "Own")
        #expect(diagram.widths == [26, 37, 37])
        #expect(diagram.rows == 1)
    }

    @Test func scopedAliasChangeShowsOnlyItsProject() throws {
        let book = try makeBook()
        let id = book.active
        let proposal = try preview(book, only: id, zones(id, "Grid"))
        let result = try #require(geometry(proposal))
        #expect(proposal.boundDisplay == screen)
        #expect(result.summary.contains("”current” skärmen \"Studio\" med id \(screen.uuidString)"))
        #expect(result.summary.contains("Sparad för skärmen · Grid · 26/37/37"))
        #expect(result.summary.contains("Arbetsyta  \"Alpha\""))
        for hidden in ["Beta", book.projects[1].id.uuidString, "Private", "41/59"] {
            #expect(!result.summary.contains(hidden))
        }
        let diagram = try #require(result.diagram)
        #expect(diagram.name == "Grid")
        #expect(diagram.widths == [26, 37, 37])
        #expect(diagram.rows == 1)
        #expect(geometry(proposal, on: side) == nil)
    }

    @Test func clearFallsBackToProjectDefault() throws {
        let book = try makeBook(override: true)
        let proposal = try preview(book, clear(book.active))
        let result = try #require(geometry(proposal))
        #expect(result.summary.contains("Arbetsytans layout · Default · 60/40"))
        #expect(!result.summary.contains("26/37/37"))
        let diagram = try #require(result.diagram)
        #expect(diagram.name == "Default")
        #expect(diagram.widths == [60, 40])
        #expect(diagram.rows == 1)
    }

    @Test func multipleProjectsHaveNoDiagram() throws {
        let book = try makeBook()
        let proposal = try preview(
            book, zones(book.active, "First"), zones(book.projects[1].id, "Second", "30/70"))
        let result = try #require(geometry(proposal))
        #expect(result.diagram == nil)
        #expect(result.summary.contains("Arbetsyta  \"Alpha\""))
        #expect(result.summary.contains("Sparad för skärmen · First · 26/37/37"))
        #expect(result.summary.contains("Arbetsyta  \"Beta\""))
        #expect(result.summary.contains("Sparad för skärmen · Second · 30/70"))
    }

    @Test func renameKeepsLayoutChangeVisible() throws {
        let book = try makeBook()
        let id = book.active
        let proposal = try preview(book, rename(id, "Gamma"), zones(id, "Grid"))
        let result = try #require(geometry(proposal))
        #expect(result.summary.contains("Arbetsyta  \"Gamma\""))
        #expect(result.summary.contains("Tidigare namn  \"Alpha\""))
        #expect(result.diagram?.widths == [26, 37, 37])
    }

    @Test func changedSourceWithSameGeometryIsExplained() throws {
        let book = try makeBook()
        let proposal = try preview(book, zones(book.active, "Default", "60/40"))
        let result = try #require(geometry(proposal))
        #expect(result.diagram == book.projects[0].options.custom)
        #expect(result.summary.contains("Sparad för skärmen · Default · 60/40"))
        #expect(result.summary.contains("Skärmen får samma layout som tidigare."))
    }

    @Test func unrelatedChangesHaveNoGeometry() throws {
        let book = try makeBook()
        let id = book.active
        #expect(try geometry(preview(book, rename(id, "Gamma"))) == nil)
        #expect(try geometry(preview(book, zones(id, "Side", display: side.uuidString))) == nil)
    }

    @Test func canceledAliasWithRenameKeepsBinding() throws {
        let book = try makeBook(override: true)
        let id = book.active
        let proposal = try preview(book, clear(id), zones(id, "Own"), rename(id, "Gamma"))
        var expected = book
        try expected.rename(id, to: "Gamma")
        #expect(proposal.after == expected)
        let result = try #require(geometry(proposal))
        #expect(proposal.boundDisplay == screen)
        #expect(result.summary.contains(screen.uuidString))
        #expect(result.summary.contains("Ingen befintlig arbetsyta får ändrad layout på skärmen."))
        #expect(result.diagram == nil)
        #expect(geometry(proposal, on: side) == nil)
    }
}
