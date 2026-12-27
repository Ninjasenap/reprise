import RepriseCore
import Testing

struct LocalRecallTests {
    private let phrase = "Ta fram fönster för att jag ska kunna jobba med "

    @Test func resolvesTheCurrentNameWithoutChangingTheBook() throws {
        var book = try ProjectBook(names: ["Other", "Atlas"])
        let id = book.projects[1].id
        try book.setLayout(.halves, for: id)
        let before = book
        for command in ["  aTLAs ", "projekt Atlas", phrase + "Atlas", (phrase + "projekt Atlas").uppercased()] {
            let request = try #require(LocalRecall.parse(command, in: book))
            #expect(request.target == id)
            #expect(request.layout == nil)
        }
        #expect(book == before)
        try book.rename(id, to: "Årets mål")
        #expect(LocalRecall.parse("Atlas", in: book) == nil)
        #expect(LocalRecall.parse("ÅRETS MÅL", in: book)?.target == id)
        #expect(LocalRecall.parse("Arets mal", in: book) == nil)
    }

    @Test func readsOneExplicitLayoutForThisRequestOnly() throws {
        let book = try ProjectBook(names: ["Atlas"])
        let choices: [(String, ZoneLayout)] = [
            ("Atlas HALVOR", .halves), ("projekt Atlas tredjedelar", .thirds),
            (phrase + "projekt Atlas 30/40/30", .focus)
        ]
        for (command, layout) in choices {
            let request = try #require(LocalRecall.parse(command, in: book))
            #expect(request.target == book.active)
            #expect(request.layout == layout)
        }
        #expect(LocalRecall.parse("Atlas", in: book)?.layout == nil)
    }

    @Test func treatsCommandWordsAsNamesWhenUnambiguous() throws {
        let book = try ProjectBook(names: ["projekt Atlas", "Nova halvor", "30/40/30", "Tredjedelar"])
        for project in book.projects {
            let request = try #require(LocalRecall.parse(phrase + project.name, in: book))
            #expect(request.target == project.id)
            #expect(request.layout == nil)
        }
        #expect(LocalRecall.parse("Nova halvor tredjedelar", in: book)?.layout == .thirds)
    }

    @Test func rejectsCompetingInterpretationsInEitherCatalogOrder() throws {
        for literal in ["projekt Atlas", "Atlas halvor", "Atlas tredjedelar", "Atlas 30/40/30"] {
            for names in [[literal, "Atlas"], ["Atlas", literal]] {
                let book = try ProjectBook(names: names)
                #expect(LocalRecall.parse(literal, in: book) == nil)
                #expect(LocalRecall.parse(phrase + literal, in: book) == nil)
            }
        }
        let book = try ProjectBook(names: ["Atlas", "projekt Atlas"])
        #expect(LocalRecall.parse(phrase + "projekt Atlas halvor", in: book) == nil)
    }

    @Test func rejectsPartialMatchesExtraInstructionsAndUnknownLayouts() throws {
        let book = try ProjectBook(names: ["Atlas", "Atlas 2"])
        for input in ["", "Atla", "Atlas 3", "Atlas!", "öppna Atlas", "Atlas 25/50/25",
                      "Atlas halvor tredjedelar", "Atlas\nAtlas 2", phrase + "projekt Atlas och Atlas 2"] {
            #expect(LocalRecall.parse(input, in: book) == nil)
        }
    }
}
