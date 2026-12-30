import Foundation
@testable import RepriseApp
import RepriseCore
import Testing

struct SavedTemplateReviewTests {
    private let screen = UUID().uuidString
    private let chat = "https://chatgpt.com/c/" + UUID().uuidString
    private let previous = #""Studio", bredder 40/60 procent, 1 rad"#
    private let replacement = #""STUDIO", bredder 26/37/37 procent, 2 rader"#
    private let unchangedDefault = "Arbetsytans standardlayout är oförändrad."
    private let unchangedDisplays = "Skärmarnas egna layouter är oförändrade."

    private func fixture() throws -> ProjectBook {
        var book = try ProjectBook(names: ["Atlas", "Other"])
        var options = ProjectOptions.empty
        options.custom = try ZoneTemplate(name: "Private default", widths: [23, 77], rows: 1)
        options.byDisplay[screen] = try ZoneTemplate(name: "Private screen", widths: [47, 53], rows: 2)
        options.resources = try ProjectResources(
            tabs: ["https://example.test/PrivateTab"], chat: chat,
            document: URL(fileURLWithPath: "/synthetic/Private.docx", isDirectory: false))
        try book.setOptions(options, for: book.active)
        return book
    }

    private func saving(_ template: ZoneTemplate, in original: ProjectBook) throws -> ProjectBook {
        var book = original
        var options = book.projects[0].options
        options.saved = [template]
        try book.setOptions(options, for: book.active)
        return book
    }

    private func expectRedacted(_ text: String) {
        for value in [screen, chat, "PrivateTab", "Private.docx", "Private default", "Private screen"] {
            #expect(!text.contains(value))
        }
    }

    @Test func listOnlyChangesIncludeTheEntireGridAndUnaffectedDefaults() throws {
        let empty = try fixture()
        let old = try saving(ZoneTemplate(name: "Studio", widths: [40, 60], rows: 1), in: empty)
        let new = try saving(ZoneTemplate(name: "STUDIO", widths: [26, 37, 37], rows: 2), in: old)
        let cases = [
            (empty, new, "Lägg till", "Ingen", replacement),
            (old, new, "Ersätt", previous, replacement),
            (new, empty, "Ta bort", replacement, "Ingen"),
            (new, old, "Ersätt", replacement, previous)
        ]
        for (before, after, action, first, last) in cases {
            let text = ConfigurationReview.summary(from: before, to: after)
            #expect(text.contains("\(action) sparad layout\nFöre  \(first)\nEfter  \(last)"))
            #expect(text.contains(unchangedDefault) && text.contains(unchangedDisplays))
            #expect(!text.contains("privata inställningar ändras"))
            expectRedacted(text)
        }
    }

    @Test(arguments: [false, true])
    func aCombinedChangeOnlyConfirmsTheUnchangedSetting(display: Bool) throws {
        let before = try fixture()
        var after = before
        var options = before.projects[0].options
        try options.setTemplate(ZoneTemplate(name: "Studio", widths: [40, 60], rows: 1),
                                display: display ? screen : nil)
        try after.setOptions(options, for: after.active)
        let text = ConfigurationReview.summary(from: before, to: after)
        #expect(text.contains(unchangedDefault) == display)
        #expect(text.contains(unchangedDisplays) != display)
    }

    @Test(arguments: [false, true])
    func bothPromptsGiveExactExamplesWithoutDisclosingPrivateValues(scoped: Bool) throws {
        func prompt(_ book: ProjectBook) throws -> String {
            try scoped ? ConfigurationReview.activePrompt(book, revision: 9)
                       : ConfigurationReview.prompt(book, revision: 9)
        }
        let base = try fixture()
        let first = try saving(ZoneTemplate(name: "Private grid", widths: [27, 73], rows: 2), in: base)
        let other = try saving(ZoneTemplate(name: "Other grid", widths: [21, 79], rows: 1), in: base)
        let text = try prompt(first)
        let alternate = try prompt(other)
        #expect(Data(text.utf8) == Data(alternate.utf8))
        expectRedacted(text)
        #expect(!text.contains("Private grid") && !text.contains("27/73"))
        #expect(text.contains(#"{"op":"saveTemplate","id":"<id>","name":"<layoutnamn>","widths":"26/37/37","rows":"2"}"#))
        #expect(text.contains(#"{"op":"forgetTemplate","id":"<id>","name":"<layoutnamn>"}"#))
        #expect(text.contains("visar antalet sparade layouter men inte deras namn. Gissa aldrig ett namn"))
        #expect(text.contains("samma namn oavsett stora och små bokstäver"))
        #expect(text.contains("Namnet måste stämma exakt, även stora och små bokstäver"))
        #expect(text.contains("standardlayout och skärmarnas egna layouter påverkas inte"))
    }
}
