import Testing
@testable import RepriseApp

struct SwitchDetailsTests {
    private func report(
        _ outcome: SwitchReport.Outcome = .completed, total: Duration = .milliseconds(42),
        applications: Duration = .zero, dock: Duration = .zero, storage: Duration = .zero,
        focus: Duration = .zero, dockRequests: Int = 0
    ) -> SwitchReport {
        SwitchReport(outcome: outcome, total: total, applications: applications, dock: dock,
                     storage: storage, focus: focus, dockRequests: dockRequests)
    }

    private func hasLine(_ prefix: String, in report: SwitchReport) -> Bool {
        report.details.split(separator: "\n").contains { $0.hasPrefix(prefix) }
    }

    @Test(arguments: [
        (0, "<1 ms"), (1, "<1 ms"), (999, "<1 ms"), (1_000, "1 ms"),
        (1_499, "1 ms"), (1_500, "2 ms"), (2_000_000, "2000 ms"),
    ])
    func formatsDuration(microseconds: Int, expected: String) {
        let title = report(total: .microseconds(microseconds)).menuTitle
        #expect(title == "Senaste byte · \(expected)…")
    }

    @Test(arguments: [
        (SwitchReport.Outcome.completed, "Senaste byte", "Bytet är klart"),
        (.focusFailed, "fokus ej bekräftat", "Reprise bytte arbetsyta"),
        (.failed, "misslyckades", "Bytet misslyckades"),
        (.incomplete, "ofullständigt", "kunde inte bekräfta återställningen"),
    ])
    func describesOutcome(outcome: SwitchReport.Outcome, title: String, detail: String) {
        let value = report(outcome)
        #expect(value.menuTitle.contains(title))
        #expect(value.menuTitle.contains("42 ms"))
        #expect(value.details.contains(detail))
    }

    @Test func separatesMeasurements() {
        let value = report(applications: .milliseconds(10), dock: .milliseconds(20),
                           storage: .milliseconds(3), focus: .milliseconds(4), dockRequests: 2)
        for line in ["Totalt · 42 ms", "Visa och dölja appar · 10 ms", "Enskilda fönster via Dock · 20 ms",
                     "Lagring · 3 ms", "Fokus · 4 ms", "Övrigt · 5 ms"] {
            #expect(hasLine(line, in: value), "Missing \(line)")
        }
        #expect(value.details.contains("Begärda fönsterändringar via Dock · 2"))
        #expect(value.details.contains("Återställningar ingår i tiden men räknas inte som nya ändringar."))
    }

    @Test func distinguishesUnusedStagesFromShortMeasurements() {
        let value = report(total: .zero)
        #expect(hasLine("Totalt · <1 ms", in: value))
        #expect(hasLine("Enskilda fönster via Dock · 0 ms", in: value))
        #expect(hasLine("Fokus · 0 ms", in: value))
        #expect(hasLine("Fokus · <1 ms", in: report(focus: .nanoseconds(1))))
    }

    @Test func computesOverheadBeforeRoundingAndClampsIt() {
        let part = Duration.microseconds(2_400)
        #expect(hasLine("Övrigt · <1 ms", in: report(
            total: .milliseconds(10), applications: part, dock: part, storage: part, focus: part)))
        #expect(hasLine("Övrigt · 0 ms", in: report(
            total: .milliseconds(5), applications: .milliseconds(9))))
    }

    @Test func showsDockAdviceOnlyWhenRelevant() {
        let marker = "macOS styr animeringen i Dock"
        #expect(!report(dock: .milliseconds(1)).details.contains(marker))
        #expect(report(dockRequests: 1).details.contains(marker))
        #expect(report(.failed, dock: .milliseconds(1)).details.contains(marker))
    }

    @Test(arguments: [SwitchReport.Outcome.failed, .incomplete])
    func interruptedSwitchNeverClaimsZeroDockRequests(outcome: SwitchReport.Outcome) {
        let missing = report(outcome, dock: .milliseconds(1))
        #expect(missing.details.contains("via Dock · okänt antal"))
        #expect(!missing.details.contains("via Dock · 0"))
        let known = report(outcome, dockRequests: 2)
        #expect(known.details.contains("via Dock · minst 2"))
        #expect(!known.details.contains("gå snabbare"))
    }

    @Test(arguments: [SwitchReport.Outcome.completed, .focusFailed])
    func offersSpeedTipOnlyForIndividualChanges(outcome: SwitchReport.Outcome) {
        #expect(!report(outcome).details.contains("gå snabbare"))
        let value = report(outcome, dockRequests: 1)
        #expect(value.details.contains("via Dock · 1"))
        #expect(value.details.contains("fäst eller minimerat"))
    }
}
