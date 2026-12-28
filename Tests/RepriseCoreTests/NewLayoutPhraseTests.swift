import Foundation
import RepriseCore
import Testing

struct NewLayoutPhraseTests {
    private let phrase = "Skapa en ny layout med 26/37/37"

    @Test(arguments: ["Spara", "Skapa"], ["", "en ", "ny ", "en ny "])
    func wordingHasNoEffectOnScope(verb: String, article: String) throws {
        let start = verb + " " + article + "layout "
        for binding in ["", "här "] {
            let expected = try #require(LayoutCommand.request("Spara layout " + binding + "26/37/37"))
            for link in ["", "med "] {
                let text = start + binding + link + "26/37/37"
                #expect(LayoutCommand.recognizes(text))
                #expect(LayoutCommand.request(text) == expected)
                #expect(LayoutCommand.request(text + " i projekt Studio") == nil)
            }
        }
    }

    @Test func activeWorkspaceSave() throws {
        #expect(LayoutCommand.recognizes(phrase))
        let request = try #require(LayoutCommand.request(phrase))
        #expect(request == LayoutCommand.request("Skapa layout 26/37/37"))
        #expect(!request.currentDisplay)
        let scoped = try #require(LayoutCommand.request("  SKAPA   en ny LAYOUT här  med 26, 37, 37 i två rader som Plan Å"))
        #expect(scoped == LayoutCommand.request("Spara layout här 26/37/37 i 2 rader som Plan Å"))
        #expect(scoped.currentDisplay)
        #expect(LayoutCommand.parse(phrase + " som Plan i projekt Studio")?.name == "Plan i projekt Studio")
    }

    @Test(arguments: [
        "Skapa en ny layout", "Skapa en ny layout med med 26/37/37", "Skapa en ny layout med26/37/37",
        "Skapa en ny layout med här 26/37/37", "Skapa en ny layout med 26/37/38",
        "Skapa en ny layout med 26/37/37 i projekt Studio",
        "Skapa en ny layout här med 26/37/37 i två rader i projekt Studio",
        "Skapa en ny layout i projekt Studio med 26/37/37",
        "Skapa\ten ny layout med 26/37/37", "Skapa en\u{200B}ny layout med 26/37/37",
        "Skapa en ny\u{00A0}layout med 26/37/37", "Skapa en ny layout med 26/37/37\n",
    ])
    func unsupportedTargetsAndMalformedClaimsCannotUseTheActiveWorkspace(_ text: String) {
        #expect(LayoutCommand.recognizes(text))
        #expect(LayoutCommand.request(text) == nil)
    }

    @Test(arguments: ["Ny layout", "Skapa en ny layoutstudio", "Skapa en nylayout", "Spara en ny layoutbilaga"])
    func unrelatedNamesStaySearchable(_ name: String) {
        #expect(!LayoutCommand.recognizes(name))
    }

    @Test func previewUsesOnlyTheSuppliedIDAndPreservesLiteralAndAmbiguousNames() throws {
        let book = try ProjectBook(names: ["Studio", "Studio layout Plan", phrase])
        let data = try JSONSerialization.data(withJSONObject: [
            "version": 1, "project": book.active.uuidString, "revision": 7,
            "command": phrase + " som Plan", "width": 5120, "height": 1415
        ])
        let request = try #require(LayoutPreviewRequest(data))
        let preview = try #require(LayoutPreview(request))
        let proposal = try preview.proposalData()
        let plan = try ConfigurationProposal.preview(proposal, in: book, revision: 7, only: book.active)
        #expect(plan.before == book)
        #expect(plan.after.active == book.active)
        #expect(plan.after.projects.dropFirst() == book.projects.dropFirst())
        #expect(plan.after.projects[0].options.saved == [preview.template])
        #expect(plan.after.projects[0].options.custom == preview.template)
        #expect(throws: ConfigurationProposal.Failure.invalid) {
            _ = try ConfigurationProposal.preview(proposal, in: book, revision: 7, only: book.projects[1].id)
        }

        let literal = try #require(LocalRecall.parse(phrase, in: plan.after))
        #expect(literal.target == book.projects[2].id)
        #expect(literal.template == nil)
        let query = "Studio layout Plan"
        #expect(LocalRecall.parse(query, in: plan.after) == nil)
        let choices = LocalRecall.candidates(query, in: plan.after)
        #expect(choices.map(\.target) == [book.active, book.projects[1].id])
        #expect(choices.first?.template == preview.template)
    }
}
