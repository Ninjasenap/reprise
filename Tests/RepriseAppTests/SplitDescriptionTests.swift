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
}
