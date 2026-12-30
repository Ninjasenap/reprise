import Foundation
@testable import RepriseApp
import RepriseCore
import Testing

struct ConfigurationSplitReviewTests {
    private let screen = UUID()
    private let heights = [[100], [60, 40], [25, 25, 50]]
    private let label = "kolumn 1: 100, kolumn 2: 60/40, kolumn 3: 25/25/50 procent, uppifrån och ned"

    private func preview(_ change: String, in book: ProjectBook) throws -> ConfigurationProposal {
        let data = Data(#"{"version":1,"revision":7,"changes":[\#(change)]}"#.utf8)
        return try .preview(data, in: book, revision: 7, currentDisplay: screen)
    }

    private func splitBook() throws -> ProjectBook {
        // Three projects, so removing one still leaves the minimum of two.
        var book = try ProjectBook(names: ["Alpha", "Beta", "Gamma"])
        var options = ProjectOptions.empty
        try options.setTemplate(ZoneTemplate(name: "Split", widths: [26, 37, 37], heights: heights))
        try book.setOptions(options, for: book.projects[1].id)
        return book
    }

    @Test func displayPreviewKeepsAndDescribesIndependentHeights() throws {
        let book = try ProjectBook(names: ["Alpha"])
        let plan = try preview(#"""
        {"op":"zones","id":"\#(book.active)","name":"Split","widths":"26/37/37","heights":"100|60/40|25/25/50","display":"current"}
        """#, in: book)
        let geometry = try #require(ConfigurationGeometry(proposal: plan, display: screen, name: "Studio"))
        #expect(geometry.diagram?.heights == heights)
        #expect(geometry.summary.contains("Höjder på skärmen  \(label)"))
        let summary = ConfigurationReview.summary(plan)
        #expect(summary.contains("Nya höjder för skärm \"\(screen.uuidString)\"  \(label)"))
        #expect(summary.contains("Nya höjder för sparad layout \"Split\"  \(label)"))
    }

    @Test func replacingASplitWithRowsShowsWhatIsLost() throws {
        let book = try splitBook()
        let id = book.projects[1].id
        let plan = try preview(
            #"{"op":"zones","id":"\#(id)","name":"Split","widths":"26/37/37","rows":"2"}"#, in: book)
        let summary = ConfigurationReview.summary(plan)
        #expect(summary.contains("Tidigare höjder för arbetsytans egna layout  \(label)"))
        #expect(!summary.contains("Nya höjder"))
        let undo = ConfigurationReview.summary(from: plan.after, to: book)
        #expect(undo.contains("Nya höjder för arbetsytans egna layout  \(label)"))
    }

    @Test func removalAndRestorationShowHeights() throws {
        let book = try splitBook()
        let plan = try preview(#"{"op":"remove","id":"\#(book.projects[1].id)"}"#, in: book)
        #expect(ConfigurationReview.summary(plan).contains("Tidigare höjder för arbetsytans egna layout  \(label)"))
        #expect(ConfigurationReview.summary(from: plan.after, to: book)
            .contains("Nya höjder för arbetsytans egna layout  \(label)"))
    }

    @Test func equalRowsNeedNoHeightLine() throws {
        #expect(ConfigurationReview.splitLabel(.preset(.thirds)) == nil)
        for rows in 1...2 {
            let template = try ZoneTemplate(name: "Rows", widths: [50, 50], rows: rows)
            #expect(ConfigurationReview.splitLabel(template) == nil)
        }
        let uneven = try ZoneTemplate(name: "Uneven", widths: [50, 50], heights: [[60, 40], [60, 40]])
        #expect(ConfigurationReview.splitLabel(uneven)
            == "kolumn 1: 60/40, kolumn 2: 60/40 procent, uppifrån och ned")
    }

    @Test func promptDocumentsHeightsWithoutPrivateValues() throws {
        let prompt = try ConfigurationReview.prompt(splitBook(), revision: 7)
        #expect(prompt.contains(ConfigurationReview.splitInstructions))
        #expect(!prompt.contains("\"Split\""))
        let examples = try ConfigurationReview.splitInstructions.components(separatedBy: "\n")
            .filter { $0.hasPrefix(#"{"op":"#) }
            .map { try JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }
        #expect(examples.count == 2)
        #expect(examples.allSatisfy(ConfigurationSchema.acceptsFields))
    }
}
