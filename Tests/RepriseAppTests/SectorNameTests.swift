import CoreText
import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

struct SectorNameTests {
    private let names = ["Planering för region A kvartalsrapport", "Planering för region B kvartalsrapport"]

    @Test func longMiddleDifferencesFitTheSmallestSectorWithoutChangingTheProject() throws {
        let book = try ProjectBook(names: names)
        let labels = SectorName.labels(book.projects.map(\.name))
        #expect(labels == ["…A…", "…B…"])
        for (size, fraction) in [(13.0, 0.184), (15.0, 0.226)] {
            let points = size * 0.82
            let base = try #require(CTFontCreateUIFontForLanguage(.system, points, nil))
            let traits = [kCTFontTraitsAttribute: [kCTFontWeightTrait: 0.3]] as CFDictionary
            let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), traits)
            let font = CTFontCreateWithFontDescriptor(descriptor, points, nil)
            func width(_ text: String) -> Double {
                let value = NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font])
                return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(value), nil, nil, nil)
            }
            #expect(names.allSatisfy { width($0) > 392 * fraction })
            #expect(labels.allSatisfy { width($0) <= 300 * fraction })
        }
        for mode in [DialMode.switchProject, .moveWindow, .recallProject] {
            #expect(mode.sectorLabel(name: book.projects[1].name, isActive: false).contains(names[1]))
        }
    }

    @Test func unaffectedNamesStayLiteral() {
        let ordinary = ["Hem", "Planering för region A", "Planering för region Syd", "Plan A 1", "Plan B 1"]
        #expect(SectorName.labels(ordinary) == ordinary)
        #expect(SectorName.labels([names[0]]) == [names[0]])
    }

    @Test func retainsGraphemesAndNumbersAcrossTheFullCatalogue() {
        let towns = ["Region A\u{030A}re kvartalsrapport", "REGION Älv kvartalsrapport"]
        let labels = SectorName.labels(towns)
        #expect(labels[0].utf8.elementsEqual("…A\u{030A}re…".utf8))
        #expect(labels[1] == "…Älv…")
        let projects = (1...12).map { "Planering för region \($0) kvartal" }
        #expect(SectorName.labels(projects) == (1...12).map { "…\($0)…" })
    }

    @Test func repeatedDifferencesAndIndependentGroupsRemainDistinct() {
        let years = ["A", "B"].flatMap { region in
            ["2025", "2026"].map { "Planering för region \(region) \($0) kvartal" }
        }
        #expect(SectorName.labels(years) == ["A…2025", "A…2026", "B…2025", "B…2026"])
        let repeated = names + ["Marknad för region A sommar", "Marknad för region B sommar"]
        let labels = SectorName.labels(repeated)
        #expect(Set(labels).count == repeated.count)
        #expect(SectorName.labels(repeated) == labels)
        let literal = names + ["…A…", "1 · …A…"]
        let escaped = SectorName.labels(literal)
        #expect(Set(escaped).count == literal.count)
        #expect(escaped.suffix(2) == literal.suffix(2))
    }

    @Test func maximumLengthAndPrefixOfAnotherNameAreSafe() {
        let side = String(repeating: "W", count: 19)
        let wide = [side + "A" + side + "W", side + "B" + side + "W"]
        let labels = SectorName.labels(wide)
        #expect(labels[0].contains("A") && labels[1].contains("B"))
        let nearEdge = ["A", "B"].map { "WW" + $0 + String(repeating: "W", count: 37) }
        #expect(SectorName.labels(nearEdge) == ["…AWWW…", "…BWWW…"])
        let prefix = ["Årsrapport 2025", "Årsrapport 2025 2025"]
        #expect(Set(SectorName.labels(prefix)).count == prefix.count)
    }
}
