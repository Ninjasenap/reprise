import RepriseCore
import Testing

struct SavedTemplatePhraseTests {
    @Test func namedTemplateDoesNotBecomeAWorkspaceDefault() throws {
        let phrase = "Spara mall 26/37/37 som Skrivrum"
        #expect(LayoutCommand.recognizes(phrase))
        let request = try #require(LayoutCommand.request(phrase))
        #expect(request.template.name == "Skrivrum")
        #expect(request.template.widths == [26, 37, 37])
        #expect(request.template.rows == 1)
        #expect(request.target == .saved && request.saveOnly && !request.currentDisplay)
        #expect(LayoutCommand.parse(phrase) == nil)

        // An explicit workspace row must still resolve to the literal project.
        let book = try ProjectBook(names: ["Other", phrase])
        let literal = try #require(LocalRecall.parse(phrase, in: book))
        #expect(literal.target == book.projects[1].id && literal.template == nil)
    }

    @Test func supportsAnUnnamedTwoRowTemplate() throws {
        let phrase = "Skapa en ny mall med 26/37/37 i två rader"
        let request = try #require(LayoutCommand.request(phrase))
        #expect(request.template.name == "26/37/37 · 2")
        #expect(request.template.rows == 2)
        #expect(request.target == .saved)
        #expect(LayoutCommand.parse(phrase) == nil)
        #expect(LayoutCommand.request("  SKAPA   NY  MALL   26, 37, 37  i  2 RADER ") == request)
    }

    @Test func sameNameAndGeometryHaveThreeDistinctTargets() throws {
        let suffix = "50/50 som här i projekt Studio"
        let workspace = try #require(LayoutCommand.request("Spara layout " + suffix))
        let display = try #require(LayoutCommand.request("Spara layout här " + suffix))
        let saved = try #require(LayoutCommand.request("Spara mall " + suffix))
        let template = workspace.template
        #expect(template.name == "här i projekt Studio")
        #expect(workspace.target == .workspace && !workspace.currentDisplay && !workspace.saveOnly)
        #expect(display.target == .display && display.currentDisplay && !display.saveOnly)
        #expect(saved.target == .saved && !saved.currentDisplay && saved.saveOnly)
        #expect(LayoutCommand.Request(template: template, target: .workspace) == workspace)
        #expect(LayoutCommand.Request(template: template, target: .display) == display)
        #expect(LayoutCommand.Request(template: template, target: .saved) == saved)
        #expect(LayoutCommand.parse("Spara layout " + suffix) == template)
        #expect(LayoutCommand.parse("Spara layout här " + suffix) == nil)
        #expect(LayoutCommand.parse("Spara mall " + suffix) == nil)
    }

    @Test(arguments: [
        "Spara mall", "Skapa en ny mall med", "Spara mall: 50/50", "Spara mall 50/50 som",
        "Spara mall här 50/50", "Skapa en ny mall HÄR med 50/50", "Skapa mall med här 50/50",
        "Skapa mall 50/50 här", "Spara mall 50/50 i projekt Studio", "Spara mall 50/50 i tre rader",
        "Spara mall 50/51", "Skapa mall 26,37/37", "Skapa mall 5/95", "Skapa mall med med 50/50",
        "Spara\tmall 50/50", "Skapa en ny\u{00A0}mall 50/50", "Spara mall 50/50\n",
        "Spara mall 50/50 som A\u{202E}B", "Skapa mall 50/50 som A\u{200B}B"
    ])
    func malformedCommandsStayReserved(_ text: String) {
        #expect(LayoutCommand.recognizes(text))
        #expect(LayoutCommand.request(text) == nil)
        #expect(LayoutCommand.parse(text) == nil)
    }

    @Test(arguments: ["Mall", "Spara mallar", "Skapa en ny mallstudio", "Spara mall_1", "Skapa mall2"])
    func otherWordsRemainSearchable(_ text: String) {
        #expect(!LayoutCommand.recognizes(text))
        #expect(LayoutCommand.request(text) == nil)
    }

    @Test func byteLimitAppliesBeforeTrimming() {
        let phrase = "Spara mall 50/50 som Å"
        let limit = phrase + String(repeating: " ", count: 512 - phrase.utf8.count)
        #expect(LayoutCommand.request(limit)?.target == .saved)
        #expect(LayoutCommand.recognizes(limit + " "))
        #expect(LayoutCommand.request(limit + " ") == nil)
    }
}
