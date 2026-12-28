import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct SplitDescriptionTests {
    private let summary = "höjder 100;60/40;25/25/50 procent"

    private func mixed() throws -> ZoneTemplate {
        try ZoneTemplate(name: "Plan", widths: [26, 37, 37], heights: [[100], [60, 40], [25, 25, 50]])
    }

    private func kompass(_ template: ZoneTemplate) throws -> KompassView {
        var book = try ProjectBook(names: ["Studio"])
        var options = ProjectOptions.empty
        options.custom = template
        try book.setOptions(options, for: book.active)
        return KompassView(item: DialItem(project: book.projects[0], apps: [], snapshot: true))
    }

    @Test func evenRowsKeepTheirShortDescription() throws {
        #expect(try ZoneTemplate(name: "En", widths: [40, 60], rows: 1).splitSummary == "1 rad")
        #expect(try ZoneTemplate(name: "Två", widths: [40, 60], rows: 2).splitSummary == "2 rader")
        #expect(ZoneTemplate.preset(.thirds).splitSummary == "1 rad")
    }

    @Test func unevenHeightsAreNeverReducedToARowCount() throws {
        #expect(try mixed().splitSummary == summary)
        let shared = try ZoneTemplate(name: "Delad", widths: [40, 60], heights: [[70, 30], [70, 30]])
        #expect(shared.splitSummary == "höjder 70/30;70/30 procent")
    }

    @Test func reviewsShowEveryColumnHeight() throws {
        _ = NSApplication.shared
        let template = try mixed()
        #expect(AppDelegate.layoutDetails(template) == "\"Plan\" · 26/37/37 · " + summary)

        var options = ProjectOptions.empty
        options.custom = template
        let stored = ConfigurationReview.describeStoredOptions(options).joined(separator: "\n")
        #expect(stored.contains("\"Plan\", bredder 26/37/37 procent, " + summary))

        let project = try ProjectBook(names: ["Studio"]).projects[0]
        let placement = RecallPlacement(project: project, display: nil, explicit: template)
        #expect(placement.summary == "Vald layout · Plan · 26/37/37 · " + summary)

        let alert = LearnedLayoutReview.alert(
            project: "Studio", display: "Testskärm", previous: template, replacement: .preset(.focus),
            overridesDisplay: true, widths: [[30, 40, 30]], area: CGSize(width: 3000, height: 1200))
        #expect(alert.informativeText.contains("\"Plan\" · 26/37/37 · " + summary))
    }

    @Test func kompassMapsZonesToTheirColumns() throws {
        let view = try kompass(mixed())
        // Row-major cells by column: 1 2 3, then 2 3, then 3.
        #expect((0..<6).map { view.share(for: $0) } == ["26 %", "37 %", "37 %", "37 %", "37 %", "37 %"])
        #expect(view.zoneDescription == "Plan. 3 kolumner. "
            + "Kolumn 1, 26 procent bred, zon 1 i full höjd. "
            + "Kolumn 2, 37 procent bred, uppifrån zon 2 med 60 procent av höjden, zon 4 med 40 procent av höjden. "
            + "Kolumn 3, 37 procent bred, uppifrån zon 3 med 25 procent av höjden, "
            + "zon 5 med 25 procent av höjden, zon 6 med 50 procent av höjden.")
    }

    @Test func kompassSharesSkipGapsInTheFirstColumns() throws {
        let view = try kompass(ZoneTemplate(name: "Sida", widths: [20, 30, 50], heights: [[100], [100], [60, 40]]))
        // Zone 4 is the lower cell in the last column, not in the first.
        #expect((0..<4).map { view.share(for: $0) } == ["20 %", "30 %", "50 %", "50 %"])
        #expect(view.zoneDescription.contains("zon 4 med 40 procent av höjden"))
    }
}
