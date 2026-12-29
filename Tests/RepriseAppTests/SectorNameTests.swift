import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

struct SectorNameTests {
    private let names = ["Planering för region A kvartalsrapport", "Planering för region B kvartalsrapport"]

    @MainActor private func sectors(_ names: [String], page: Range<Int>? = nil, diameter: CGFloat) -> [DialLabel] {
        let short = SectorName.labels(names), page = page ?? names.indices
        return page.map {
            KransView.label(names[$0], short: short[$0], sector: $0 - page.lowerBound, sectors: page.count,
                            diameter: diameter).label
        }
    }

    @MainActor @Test func ordinaryNamesAreWhole() {
        let ordinary = ["Kommunikation", "Kod", "Politik", "Systemförvaltning", "Ekonomi och budget", "Utveckling"]
        for diameter in [392, 440] as [CGFloat] {
            for label in sectors(ordinary, diameter: diameter) { #expect(label.whole, "\(label.lines)") }
            for label in sectors(ordinary + ["Foto", "Hem"], diameter: diameter) { #expect(label.whole, "\(label.lines)") }
        }
        #expect(sectors(ordinary, diameter: 440)[0] == DialLabel(lines: ["Kommunikation"], size: 16, whole: true))
        // Also wherever the name is.
        for sector in 0..<6 {
            let label = KransView.label("Kommunikation", short: "", sector: sector, sectors: 6, diameter: 440).label
            #expect(label.lines == ["Kommunikation"] && label.size >= 14, "\(sector) \(label)")
        }
    }

    @MainActor @Test func appNamesAreWhole() {
        let room = DialFan(count: 3, diameter: 440, sector: 0, sectors: 6).name ?? .zero
        func lines(_ name: String) -> [String] {
            let label = DialFanView.fit(name, short: name, in: room)
            #expect(label.whole && label.size >= 14 && 2 * DialText.lineHeight(label.size) <= room.height)
            return label.lines
        }
        #expect(lines("Systeminställningar") == ["System-", "inställningar"])
        #expect(lines("Microsoft Outlook") == ["Microsoft", "Outlook"])
        #expect(lines("Visual Studio Code") == ["Visual", "Studio Code"])
        #expect(lines("Safari 2") == ["Safari 2"])
    }

    @MainActor @Test func aHyphenDividesAtACompoundWhereOneIsKnown() {
        #expect(DialText.divisions("Kundkommunikation") == [4])
        #expect(DialText.divisions("Lösenordshanterare") == [9])
        #expect(DialText.divisions("Kod").isEmpty)
        #expect(DialText.breaks("A-B C", hyphens: false).map { [$0.0, $0.1] } == [["A-", "B C"], ["A-B", "C"]])
        for (first, second) in DialText.breaks("Min Kundkommunikation", hyphens: true) {
            #expect((first.hasSuffix("-") ? String(first.dropLast()) + second : first + " " + second)
                == "Min Kundkommunikation")
        }
    }

    @MainActor @Test func extremeNamesStayDistinctAndInsideTheSmallestSector() throws {
        let book = try ProjectBook(names: names)
        #expect(SectorName.labels(names) == ["…A…", "…B…"])
        let extreme = names + ["Planeringsförutsättningarna för enhet Norr", "Planeringsförutsättningarna för enhet Söder"]
            .map { String($0.prefix(40)) } + [String(repeating: "W", count: 40), "Kod"]
        for diameter in [300, 440] as [CGFloat] {
            let labels = sectors(extreme, diameter: diameter)
            #expect(Set(labels.map(\.lines)).count == extreme.count)
            for (name, label) in zip(extreme, labels) {
                let widest = label.lines.map { DialText.width($0, DialText.font(label.size)) }.max() ?? 0
                #expect(widest <= diameter * 0.4, "\(diameter) \(label.lines)")
                #expect(label.whole == (label.lines.joined(separator: " ") == name || label.lines.joined() == name
                    || label.lines.first?.hasSuffix("-") == true))
            }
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
