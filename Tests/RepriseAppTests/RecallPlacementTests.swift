import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

@Suite("Recall placement")
struct RecallPlacementTests {
    @Test func delayedPlacementRespectsManualInputAndSpaceChanges() {
        typealias Context = RecallPlacement.Context
        let preview = Context(drag: 1, manual: 2, display: 3, monitoring: true, buttonDown: false)
        #expect(preview.permitsPlacement(after: preview))
        for current in [
            Context(drag: 2, manual: 2, display: 3, monitoring: true, buttonDown: false),
            Context(drag: 1, manual: 3, display: 3, monitoring: true, buttonDown: false),
            Context(drag: 1, manual: 2, display: 4, monitoring: true, buttonDown: false),
            Context(drag: 1, manual: 2, display: 3, monitoring: true, buttonDown: true),
            Context(drag: 1, manual: 2, display: 3, monitoring: false, buttonDown: false)
        ] {
            #expect(!current.permitsPlacement(after: preview))
            if !current.monitoring || current.buttonDown {
                #expect(!current.permitsPlacement(after: current))
            }
        }
    }

    private static let display = UUID().uuidString
    private static let otherDisplay = UUID().uuidString

    private func makeProject(
        _ configure: (inout ProjectOptions) throws -> Void = { _ in }
    ) throws -> ProjectBook.Project {
        var book = try ProjectBook(names: ["Fixture"])
        var options = ProjectOptions.empty
        try configure(&options)
        try book.setOptions(options, for: book.active)
        return book.projects[0]
    }

    @Test("An explicit layout wins and is the only source marked explicit")
    func explicitLayoutWins() throws {
        let widths = try #require(ZoneTemplate.parseWidths("26/37/37"))
        let requested = try ZoneTemplate(name: "26/37/37", widths: widths, rows: 1)
        let saved = try ZoneTemplate(name: "Granska", widths: [60, 40], rows: 1)
        let project = try makeProject { options in
            try options.setTemplate(saved, display: Self.display)
        }

        let explicit = RecallPlacement(project: project, display: Self.display, explicit: requested)
        #expect(explicit.template == requested)
        #expect(explicit.source == .explicit)
        #expect(explicit.isExplicit)
        #expect(explicit.summary == "Vald layout · 26/37/37")

        // Requesting the saved layout by hand is still an explicit choice.
        let repeated = RecallPlacement(project: project, display: Self.display, explicit: saved)
        let inferred = RecallPlacement(project: project, display: Self.display, explicit: nil)
        #expect(repeated.template == inferred.template)
        #expect(repeated.isExplicit)
        #expect(!inferred.isExplicit)
    }

    @Test("Saved display precedes project custom, which precedes the preset")
    func inferredPrecedence() throws {
        let custom = try ZoneTemplate(name: "Skriva", widths: [70, 30], rows: 1)
        let saved = try ZoneTemplate(name: "Granska", widths: [26, 37, 37], rows: 1)
        let project = try makeProject { options in
            try options.setTemplate(custom)
            try options.setTemplate(saved, display: Self.display)
        }

        let matching = RecallPlacement(project: project, display: Self.display, explicit: nil)
        #expect(matching.template == saved)
        #expect(matching.source == .display)
        #expect(matching.summary == "Sparad för skärmen · Granska · 26/37/37")

        // An unknown or missing display must never borrow another display's layout.
        for display in [Self.otherDisplay, nil] as [String?] {
            let placement = RecallPlacement(project: project, display: display, explicit: nil)
            #expect(placement.template == custom)
            #expect(placement.source == .project)
            #expect(!placement.isExplicit)
        }

        let displayOnly = try makeProject { options in
            try options.setTemplate(saved, display: Self.display)
        }
        let fallback = RecallPlacement(project: displayOnly, display: Self.otherDisplay, explicit: nil)
        #expect(fallback.template == .preset(.focus))
        #expect(fallback.source == .fallback)
        #expect(!fallback.isExplicit)
    }

    @Test("Names that only spell out the widths are not repeated")
    func widthsOnlyNamesAreOmitted() throws {
        let project = try makeProject()

        // The focus preset is named "30 / 40 / 30".
        let preset = RecallPlacement(project: project, display: nil, explicit: nil)
        #expect(preset.summary == "Standardlayout · 30/40/30")

        let commas = try ZoneTemplate(name: "26, 37, 37", widths: [26, 37, 37], rows: 2)
        let placement = RecallPlacement(project: project, display: nil, explicit: commas)
        #expect(placement.summary == "Vald layout · 26/37/37 · 2 rader")
    }

    @Test("A placement error preserves the resource result, layout and recovery advice")
    func partial() throws {
        let placement = RecallPlacement(project: try makeProject(), display: nil, explicit: nil)
        let status = "Word-dokumentet visas. Länkarna har skickats till Edge."
        let report = placement.failure(after: status, error: Desktop.Problem.retryPlacement)
        #expect(report.hasPrefix(status))
        #expect(report.contains(placement.summary))
        #expect(report.contains(Desktop.Problem.retryPlacement.rawValue))
    }

    @Test("Layouts sharing a name stay distinguishable by geometry")
    func identicalNamesShowGeometry() throws {
        let project = try makeProject()
        let templates = [
            try ZoneTemplate(name: "Fokus", widths: [26, 37, 37], rows: 1),
            try ZoneTemplate(name: "Fokus", widths: [20, 60, 20], rows: 1),
            try ZoneTemplate(name: "Fokus", widths: [26, 37, 37], rows: 2)
        ]

        let summaries = templates.map {
            RecallPlacement(project: project, display: nil, explicit: $0).summary
        }
        #expect(summaries == [
            "Vald layout · Fokus · 26/37/37",
            "Vald layout · Fokus · 20/60/20",
            "Vald layout · Fokus · 26/37/37 · 2 rader"
        ])
    }
}
