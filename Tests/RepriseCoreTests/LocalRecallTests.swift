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
            #expect(request.template == nil)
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
            (phrase + "projekt Atlas 30/40/30", .focus), ("Atlas 30, 40, 30", .focus)
        ]
        for (command, layout) in choices {
            let request = try #require(LocalRecall.parse(command, in: book))
            #expect(request.target == book.active)
            #expect(request.layout == layout)
            #expect(request.template == ZoneTemplate.preset(layout))
        }
        #expect(LocalRecall.parse("Atlas", in: book)?.layout == nil)
    }

    @Test func readsCustomWidthsWithoutChangingTheBook() throws {
        let book = try ProjectBook(names: ["Other", "Studio"])
        let before = book
        let choices: [(String, String, [Int])] = [
            ("Studio 26/37/37", "26/37/37", [26, 37, 37]),
            ("Studio 26, 37, 37", "26/37/37", [26, 37, 37]),
            ("projekt Studio 26,37,37", "26/37/37", [26, 37, 37]),
            (phrase + "projekt Studio 25/50/25", "25/50/25", [25, 50, 25]),
            ("Studio 50/50", "50/50", [50, 50])
        ]
        for (command, name, widths) in choices {
            let request = try #require(LocalRecall.parse(command, in: book))
            let template = try #require(request.template)
            #expect(request.target == book.projects[1].id)
            #expect(request.layout == nil)
            #expect(template.name == name)
            #expect(template.widths == widths)
            #expect(template.rows == 1)
            #expect(template.presetLayout == nil)
        }
        #expect(book == before)
    }

    @Test func keepsExplicitPercentagesDistinctFromEqualThirds() throws {
        let book = try ProjectBook(names: ["Studio"])
        let explicit = try #require(LocalRecall.parse("Studio 33/34/33", in: book)?.template)
        let thirds = try #require(LocalRecall.parse("Studio tredjedelar", in: book)?.template)
        #expect(explicit.widths == [33, 34, 33])
        #expect(explicit.presetLayout == nil)
        #expect(thirds.presetLayout == .thirds)
        #expect(explicit != thirds)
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

    @Test func treatsWidthsAsPartOfALiteralNameWhenUnambiguous() throws {
        let book = try ProjectBook(names: ["Studio 26/37/37"])
        let literal = try #require(LocalRecall.parse("Studio 26/37/37", in: book))
        #expect(literal.target == book.projects[0].id)
        #expect(literal.template == nil)
        let sized = try #require(LocalRecall.parse("Studio 26/37/37 25/50/25", in: book))
        #expect(sized.template?.widths == [25, 50, 25])

        let invalidSum = try ProjectBook(names: ["Studio", "Studio 26/37/36"])
        let exact = try #require(LocalRecall.parse("Studio 26/37/36", in: invalidSum))
        #expect(exact.target == invalidSum.projects[1].id)
        #expect(exact.template == nil)
    }

    @Test func rejectsCompetingInterpretationsInEitherCatalogOrder() throws {
        for literal in ["projekt Atlas", "Atlas halvor", "Atlas tredjedelar", "Atlas 30/40/30",
                        "Atlas 30, 40, 30", "Atlas 26/37/37", "Atlas 26, 37, 37"] {
            for names in [[literal, "Atlas"], ["Atlas", literal]] {
                let book = try ProjectBook(names: names)
                #expect(LocalRecall.parse(literal, in: book) == nil)
                #expect(LocalRecall.parse(phrase + literal, in: book) == nil)
            }
        }
        let book = try ProjectBook(names: ["Atlas", "projekt Atlas"])
        #expect(LocalRecall.parse(phrase + "projekt Atlas halvor", in: book) == nil)
        #expect(LocalRecall.parse("projekt Atlas 26/37/37", in: book) == nil)
    }

    @Test func matchesUnicodeNamesButOnlyASCIIWidths() throws {
        let book = try ProjectBook(names: ["Årets mål"])
        for command in ["ÅRETS MÅL 26/37/37", "A\u{30A}rets ma\u{30A}l 26, 37, 37"] {
            let request = try #require(LocalRecall.parse(command, in: book))
            #expect(request.target == book.projects[0].id)
            #expect(request.template?.widths == [26, 37, 37])
        }
        for command in ["Arets mal 26/37/37", "Årets mål \u{FF12}\u{FF16}/37/37",
                        "Årets mål 26\u{FF0F}37\u{FF0F}37", "Årets mål 26\u{301}/37/37"] {
            #expect(LocalRecall.parse(command, in: book) == nil)
        }
    }

    @Test func rejectsPartialMatchesExtraInstructionsAndUnknownLayouts() throws {
        let book = try ProjectBook(names: ["Atlas", "Atlas 2"])
        for input in ["", "Atla", "Atlas 3", "Atlas!", "öppna Atlas", "Atlas 25/50/26",
                      "Atlas 26/37/36", "Atlas 26/37,37", "Atlas 5/95", "Atlas 100",
                      "Atlas 26/37/37 halvor", "Atlas26/37/37",
                      "Atlas halvor tredjedelar", "Atlas\nAtlas 2", phrase + "projekt Atlas och Atlas 2"] {
            #expect(LocalRecall.parse(input, in: book) == nil)
        }
    }
}
