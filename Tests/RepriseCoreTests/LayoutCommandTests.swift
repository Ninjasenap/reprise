import RepriseCore
import Testing

@Suite struct LayoutCommandTests {
    @Test(arguments: [
        "spara layout", "SKAPA LAYOUT", "  Spara   layout  ",
        "Spara layout 26/37/37 som Fördelning", "Skapa layout 99/99",
        "spara layout: 50/50", "spara layout, tack", "spara layout/", "spara layout-A",
        "spara layout\n50/50", "\tspara\tlayout\t50/50", "\r\nskapa layout",
    ])
    func recognizesCommands(_ text: String) {
        #expect(LayoutCommand.recognizes(text))
    }

    @Test(arguments: [
        "", "spara", "layout", "sparalayout", "spara-layout", "öppna layout 50/50",
        "spara layouten", "spara layout2", "spara layout_A", "spara layoutå",
        "spara layout\u{301}", "vill du spara layout 50/50",
    ])
    func ignoresOtherText(_ text: String) {
        #expect(!LayoutCommand.recognizes(text))
        #expect(LayoutCommand.parse(text) == nil)
    }

    @Test func parsesNamedLayout() throws {
        let template = try #require(LayoutCommand.parse("Spara layout 26/37/37 som Fördelning"))
        #expect(template.name == "Fördelning")
        #expect(template.widths == [26, 37, 37])
        #expect(template.rows == 1)
    }

    @Test func parsesCommasAndRows() throws {
        let template = try #require(LayoutCommand.parse("Skapa layout 26, 37, 37 i två rader som Planering"))
        #expect(template.name == "Planering")
        #expect(template.widths == [26, 37, 37])
        #expect(template.rows == 2)
    }

    @Test(arguments: [
        ("i två rader", 2), ("I TVÅ RADER", 2), ("i tva\u{30A} rader", 2), ("i 2 rader", 2),
        ("i en rad", 1), ("i 1 rad", 1), ("", 1),
    ])
    func parsesRowPhrases(_ phrase: String, _ rows: Int) throws {
        let template = try #require(LayoutCommand.parse("spara layout 50/50 \(phrase)"))
        #expect(template.rows == rows)
        #expect(template.presetLayout == nil)
        #expect(template.name == (rows == 2 ? "50/50 · 2" : "50/50"))
    }

    @Test func defaultNameUsesSlashes() {
        #expect(LayoutCommand.parse("spara layout 26 , 37,37")?.name == "26/37/37")
    }

    @Test func permitsExtraSpaces() throws {
        let template = try #require(LayoutCommand.parse("  SPARA   layout  50 / 50   i  2  rader   SOM   Min  Vy  "))
        #expect(template.name == "Min  Vy")
        #expect(template.rows == 2)
    }

    @Test(arguments: ["som i två rader", "i två rader", "Spara layout 60/40", "ÅÄÖ åäö"])
    func treatsNameAsData(_ name: String) throws {
        let template = try #require(LayoutCommand.parse("spara layout 50/50 som \(name)"))
        #expect(template.name == name)
        #expect(template.widths == [50, 50])
        #expect(template.rows == 1)
    }

    @Test(arguments: [
        // Widths
        "spara layout", "spara layout som Vy", "spara layout 100", "spara layout 50/49",
        "spara layout 5/95", "spara layout 26/37,37", "spara layout 50/50/", "spara layout 50 50",
        "spara layout 50/50 2", "spara layout: 50/50", "spara layout 050/50",
        "spara layout 10/10/10/10/10/10/40", "spara layout ５０/５０",
        // Rows
        "spara layout 50/50 i", "spara layout 50/50 i tre rader", "spara layout 50/50 i två rad",
        "spara layout 50/50 i en rader", "spara layout 50/50 i 2 rader i 2 rader",
        // Names and trailing text
        "spara layout 50/50 som", "spara layout 50/50 som   ", "spara layout 50/50som Vy",
        "spara layout 50/50 tack", "spara layout 50/50.", "spara layout 50/50 i 2 rader nu",
        "spara layout 50/50 som abcdefghijklmnopqrstuvwxyzabcdefg",
        // Control characters, non-ASCII spaces and invisible characters
        "spara\tlayout 50/50", "spara layout\n50/50", "spara layout 50/50\n",
        "spara layout 50/50 som Vy\n", "spara layout 50/50 som A\tB", "spara layout 50/50 som A\u{0}B",
        "spara\u{A0}layout 50/50", "spara layout 50/50 som\u{A0}Vy",
        "spara layout 50/50 som A\u{200B}B", "spara layout 50/50 som A\u{202E}B",
        "spara layout 50/50 som A\u{2028}B", "spara layout 50/50 som A\u{034F}B",
    ])
    func claimsButRejectsMalformedCommands(_ text: String) {
        #expect(LayoutCommand.recognizes(text))
        #expect(LayoutCommand.parse(text) == nil)
    }

    @Test func enforcesByteLimit() {
        let command = "spara layout 50/50 som Å"
        let longest = command + String(repeating: " ", count: 512 - command.utf8.count)
        #expect(LayoutCommand.parse(longest) != nil)
        #expect(LayoutCommand.parse(longest + " ") == nil)
        #expect(LayoutCommand.recognizes(longest + " "))
    }
}
