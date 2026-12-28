import RepriseCore
import Testing

struct LocalRecallTests {
    @Test func commandDetectionPreservesAmbiguityAndInvalidLayoutAttempts() throws {
        let book = try ProjectBook(names: ["Studio", "Studio Nord", "Studio halvor"])
        #expect(!LocalRecall.interpret("Studio n", projects: book.projects).preserve)
        for request in ["Studio halvor", "Studio 26/37/38", "Studio layout Saknas"] {
            #expect(LocalRecall.interpret(request, projects: book.projects).preserve)
            #expect(LocalRecall.parse(request, in: book) == nil)
        }
        #expect(LocalRecall.interpret("Studio 26/37/37", projects: book.projects).preserve)
    }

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
            #expect(LocalRecall.candidates(command, in: book) == [request])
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

    @Test func readsSavedLayoutNamesWithoutChangingTheBook() throws {
        var book = try ProjectBook(names: ["Other", "Studio"])
        let id = book.projects[1].id
        let desk = try ZoneTemplate(name: "Skrivbord", widths: [26, 37, 37], rows: 2)
        let wide = try ZoneTemplate(name: "Stora Skärmen Hemma", widths: [20, 60, 20], rows: 1)
        var options = ProjectOptions.empty
        try options.setTemplate(desk)
        try options.setTemplate(wide)
        try book.setOptions(options, for: id)
        let before = book

        let choices: [(String, ZoneTemplate)] = [
            ("Studio layout Skrivbord", desk), ("  sTUDIO LayOut sKRIVBORD ", desk),
            ("projekt Studio layout Skrivbord", desk), (phrase + "Studio layout Skrivbord", desk),
            ("Studio layout stora skärmen hemma", wide),
            ((phrase + "projekt Studio layout Stora Skärmen Hemma").uppercased(), wide)
        ]
        for (command, template) in choices {
            let request = try #require(LocalRecall.parse(command, in: book))
            #expect(request.target == id)
            #expect(request.template == template)
            #expect(request.layout == nil)
        }
        for command in ["Studio Skrivbord", "Studio layout", "Studio layout Skriv",
                        "Studio layout Skrivbord 2", "Studio layout Stora Skärmen", "Studio layout Skärmen Hemma",
                        "Studio layout Skrivbord halvor", "StudioSkrivbord", "Skrivbord"] {
            #expect(LocalRecall.parse(command, in: book) == nil)
        }
        let plain = try #require(LocalRecall.parse("Studio", in: book))
        #expect(plain.target == id)
        #expect(plain.template == nil)
        #expect(book == before)
    }

    @Test func keepsSavedLayoutsScopedToTheirProject() throws {
        var book = try ProjectBook(names: ["Studio", "Atlas"])
        let studio = book.projects[0].id
        let atlas = book.projects[1].id
        let studioDesk = try ZoneTemplate(name: "Skrivbord", widths: [26, 37, 37], rows: 1)
        var options = ProjectOptions.empty
        options.saved = [studioDesk]
        try book.setOptions(options, for: studio)

        #expect(LocalRecall.parse("Atlas layout Skrivbord", in: book) == nil)

        let atlasDesk = try ZoneTemplate(name: "Skrivbord", widths: [60, 40], rows: 2)
        options.saved = [atlasDesk]
        try book.setOptions(options, for: atlas)

        let first = try #require(LocalRecall.parse("Studio layout Skrivbord", in: book))
        #expect(first.target == studio)
        #expect(first.template == studioDesk)
        let second = try #require(LocalRecall.parse("Atlas layout Skrivbord", in: book))
        #expect(second.target == atlas)
        #expect(second.template == atlasDesk)
    }

    @Test func rejectsSavedLayoutsThatCompeteWithALiteralProject() throws {
        let desk = try ZoneTemplate(name: "Skrivbord", widths: [26, 37, 37], rows: 1)
        for names in [["Studio", "Studio layout Skrivbord"], ["Studio layout Skrivbord", "Studio"]] {
            var book = try ProjectBook(names: names)
            let studio = try #require(book.projects.first(where: { $0.name == "Studio" }))
            let literal = try #require(book.projects.first(where: { $0.name == "Studio layout Skrivbord" }))

            // Without the saved layout, only the literal project matches.
            let exact = try #require(LocalRecall.parse("Studio layout Skrivbord", in: book))
            #expect(exact.target == literal.id)
            #expect(exact.template == nil)
            #expect(LocalRecall.candidates("Studio layout Skrivbord", in: book) == [exact])

            var options = ProjectOptions.empty
            options.saved = [desk]
            try book.setOptions(options, for: studio.id)
            for command in ["Studio layout Skrivbord", "projekt studio layout skrivbord", phrase + "Studio layout Skrivbord"] {
                let found = LocalRecall.candidates(command, in: book)
                #expect(found.map(\.target) == book.projects.map(\.id))
                #expect(found.map(\.template) == names.map { $0 == "Studio" ? desk : nil })
                #expect(LocalRecall.parse(command, in: book) == nil)
            }
            let sized = try #require(LocalRecall.parse("Studio layout Skrivbord halvor", in: book))
            #expect(sized.target == literal.id)
            #expect(sized.layout == .halves)
        }
    }

    @Test func distinguishesBuiltInLayoutsFromSavedNames() throws {
        var book = try ProjectBook(names: ["Studio"])
        var options = ProjectOptions.empty
        options.saved = [
            try ZoneTemplate(name: "Halvor", widths: [70, 30], rows: 1),
            try ZoneTemplate(name: "26/37/37", widths: [60, 40], rows: 2)
        ]
        try book.setOptions(options, for: book.projects[0].id)

        #expect(LocalRecall.parse("Studio halvor", in: book)?.template == ZoneTemplate.preset(.halves))
        let sized = try #require(LocalRecall.parse("Studio 26/37/37", in: book)?.template)
        #expect(sized.widths == [26, 37, 37])
        #expect(sized.rows == 1)
        #expect(LocalRecall.parse("Studio layout halvor", in: book)?.template == options.saved[0])
        #expect(LocalRecall.parse("Studio layout 26/37/37", in: book)?.template == options.saved[1])
    }

    @Test func candidatesKeepProjectOrderForUnicodeAndNumericReadings() throws {
        let numeric = try ZoneTemplate(name: "26/37/37", widths: [26, 37, 37], rows: 1)
        for (base, suffix, template) in [("Årets mål", "halvor", ZoneTemplate.preset(.halves)),
                                        ("Atlas", "26/37/37", numeric)] {
            let literal = base + " " + suffix
            for names in [[base, literal], [literal, base]] {
                let book = try ProjectBook(names: names)
                for command in [literal.uppercased(), phrase + literal] {
                    let found = LocalRecall.candidates(command, in: book)
                    #expect(found.map(\.target) == book.projects.map(\.id))
                    #expect(found.map(\.template) == names.map { $0 == base ? template : nil })
                    #expect(LocalRecall.parse(command, in: book) == nil)
                }
            }
        }
    }

    @Test func candidatesCollectAllLiteralPrefixReadings() throws {
        let names = ["Atlas", "projekt Atlas", "projekt Atlas halvor", "Atlas halvor"]
        for ordered in [names, Array(names.reversed())] {
            let book = try ProjectBook(names: ordered)
            let found = LocalRecall.candidates("projekt Atlas halvor", in: book)
            #expect(found.map(\.target) == book.projects.map(\.id))
            #expect(found.map(\.layout) == ordered.map { $0.hasSuffix(" halvor") ? nil : .halves })
        }
    }

    @Test func candidatesRejectInvalidInput() throws {
        let book = try ProjectBook(names: ["Atlas", "Atlas Nord"])
        for command in ["", "   ", "Atl", "Saknas", "Atlas 26/37/38", "Atlas layout Saknas", "Atlas halvor extra"] {
            #expect(LocalRecall.candidates(command, in: book).isEmpty)
        }
        let single = LocalRecall.candidates(" atlas ", in: book)
        #expect(single.map(\.target) == [book.projects[0].id])
        #expect(single.first == LocalRecall.parse("Atlas", in: book))
    }
}
