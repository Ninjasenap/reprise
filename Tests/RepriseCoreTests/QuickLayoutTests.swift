import Foundation
import Testing
@testable import RepriseCore

@Suite("QuickLayout")
struct QuickLayoutTests {
    @Test("Supported grids are claimed and match the canonical bare grid", arguments: [
        "26/37/37", "26, 37, 37", "  26/37/37  ", "26%/37%/37%", "26% / 37% / 37%",
        "26 % / 37 % / 37 %", "26%, 37%, 37%", "26 %, 37 %, 37 %",
        "26\u{A0}% / 37\u{A0}% / 37\u{A0}%", "26\u{202F}%, 37\u{202F}%, 37\u{202F}%",
    ])
    func supported(text: String) throws {
        #expect(QuickLayout.recognizes(text))
        for (suffix, rows) in [("", 1), (" i en rad", 1), (" i två rader", 2), (" i 2 rader", 2)] {
            let template = try #require(QuickLayout.parse(text + suffix), "\(text + suffix)")
            let bare = try #require(QuickLayout.parse("26/37/37" + suffix))
            #expect(template.widths == [26, 37, 37])
            #expect(template.rows == rows)
            #expect(template.name == "26/37/37")
            #expect(template.name == bare.name)
            #expect(template.widths == bare.widths && template.rows == bare.rows)
        }
    }

    @Test("Malformed grids stay claimed but never parse", arguments: [
        // Missing widths
        "26/", "26 / x", "26//37", "26/37/", "26, , 37", "26%/%/37%", "26%%/37%/37%",
        // Mixed or absent separators, partial percent signs
        "26/37,37", "26%/37%,37%", "26% 37% 37%", "26%37%37%",
        "26/37/37%", "26%/37/37%", "26%/37%/37",
        // Bad suffixes
        "26/37/37 projekt", "26/37/37 som Planering", "26/37/37i två rader", "26/37/37 i",
        "26/37/37 i tre rader", "26 % / 37 % / 37 % i två", "26%, 37%, 37% i två rader extra",
    ])
    func malformed(text: String) {
        #expect(QuickLayout.recognizes(text))
        #expect(QuickLayout.parse(text) == nil)
    }

    @Test("Invisible characters are claimed but rejected", arguments: [
        "\u{200B}26/37/37", "\u{FEFF}26/37/37", "\t26/37/37", "\n26/37/37", "\u{A0}26/37/37",
        "26\u{200B}/37/37", "26\u{2060}%/37%/37%", "26/37/37\n", "26/37/37\u{200D}",
        "26\u{301}/37/37", "26%\u{301}/37%/37%", "26%\u{A0}/ 37% / 37%", "26\u{A0}/37/37",
    ])
    func invisible(text: String) {
        #expect(QuickLayout.recognizes(text))
        #expect(QuickLayout.parse(text) == nil)
    }

    @Test("Names and ordinary numeric prefixes keep keyboard authority", arguments: [
        "", "   ", "2026", "2026 26/37/37", "2026 26 % / 37 % / 37 %", "23 april 26/37/37",
        "26 projekt", "3D/ritning", "365 dagar", "Projekt 26/37/37", "/37/37", "% 26",
        "Spara layout 26/37/37",
    ])
    func names(text: String) {
        #expect(!QuickLayout.recognizes(text))
        #expect(QuickLayout.parse(text) == nil)
    }

    @Test("Overlength input is claimed but rejected")
    func overlength() {
        let gap = String(repeating: " ", count: 600)
        for text in ["26/37/37\(gap)i två rader", "26%\(gap)/ 37% / 37%"] {
            #expect(QuickLayout.recognizes(text))
            #expect(QuickLayout.parse(text) == nil)
        }
        #expect(ZoneTemplate.parseHumanWidths("26%\(gap)/ 37% / 37%") == nil)
    }

    @Test("The wire format stays strict while the human format accepts percent", arguments: [
        "26%/37%/37%", "26 % / 37 % / 37 %", "26%, 37%, 37%", "26\u{A0}%/37\u{A0}%/37\u{A0}%",
    ])
    func strictWire(text: String) {
        #expect(ZoneTemplate.parseWidths(text) == nil)
        #expect(ZoneTemplate.parseHumanWidths(text) == [26, 37, 37])
        #expect(ZoneTemplate.parseWidths("26/37/37") == [26, 37, 37])
        #expect(ZoneTemplate.parseHumanWidths("26/37/37") == [26, 37, 37])
        #expect(LayoutCommand.temporary(" " + text) == nil)
    }

    @Test(arguments: ["Spara mall", "Spara layout", "Spara layout här"])
    func percentSignsProduceIdenticalUnapprovedPreviewAndGeometry(prefix: String) throws {
        let project = UUID().uuidString
        func preview(_ grid: String) throws -> Data {
            let input: [String: Any] = ["version": 1, "project": project, "revision": 8,
                                        "command": prefix + " " + grid + " i två rader som Planering",
                                        "width": 5120, "height": 1415]
            let data = try JSONSerialization.data(withJSONObject: input)
            let request = try #require(LayoutPreviewRequest(data))
            let result = try #require(LayoutPreview(request))
            return try result.encoded()
        }
        let plain = try preview("26/37/37")
        #expect(try preview("26 % / 37 % / 37 %") == plain)
        #expect(try preview("26%, 37%, 37%") == plain)
    }

    @Test func namedProjectStillOwnsItsTemporaryGrid() throws {
        let book = try ProjectBook(names: ["Studio", "2026"])
        let request = try #require(LocalRecall.parse("2026 26 %, 37 %, 37 % i två rader", in: book))
        #expect(request.target == book.projects[1].id)
        #expect(request.template?.widths == [26, 37, 37])
        #expect(request.template?.rows == 2)
    }

    @Test("Save commands accept human widths", arguments: [
        "26/37/37", "26 % / 37 % / 37 %", "26%, 37%, 37%", "26\u{202F}%/37\u{202F}%/37\u{202F}%",
    ])
    func saved(grid: String) throws {
        let mall = try #require(LayoutCommand.request("Spara mall \(grid) i två rader som Skrivrum"))
        #expect(mall.target == .saved && mall.saveOnly)
        #expect(mall.template.name == "Skrivrum")
        #expect(mall.template.widths == [26, 37, 37] && mall.template.rows == 2)

        let layout = try #require(LayoutCommand.parse("Spara layout \(grid) i två rader"))
        #expect(layout.name == "26/37/37 · 2")
        #expect(layout.widths == [26, 37, 37] && layout.rows == 2)
    }
}
