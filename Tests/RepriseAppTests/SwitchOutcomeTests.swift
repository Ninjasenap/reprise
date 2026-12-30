import Testing
@testable import RepriseApp

/// What a committed switch says about focus and zones. Synthetic counts only.
struct SwitchOutcomeTests {
    private static let everyFocus: [SwitchOutcome.Focus] = [
        .nothingToFocus, .confirmed(reads: 1), .confirmed(reads: 4), .refused,
        .unconfirmed(reads: 1, answered: false), .unconfirmed(reads: 9, answered: true), .interrupted,
    ]

    /// The live fault: an app that had not yet answered as frontmost kept every window out of its zone.
    @Test func zonesArePlacedWheneverInputIsUnchanged() {
        for focus in Self.everyFocus {
            #expect(SwitchOutcome.placesZones(after: focus) == (focus != .interrupted), "\(focus)")
        }
    }

    @Test func onlyConfirmedOrEmptyFocusIsSettled() {
        let settled = Self.everyFocus.filter(\.settled)
        #expect(settled == [.nothingToFocus, .confirmed(reads: 1), .confirmed(reads: 4)])
    }

    @Test func cleanSwitchHasNoWarning() {
        var zones = ZoneOutcome()
        zones.placed = 2
        zones.inPlace = 1
        zones.keptByHand = 1
        let outcome = SwitchOutcome(focus: .confirmed(reads: 2), zones: zones)
        #expect(outcome.warning == nil)
        #expect(!outcome.needsAttention)
        #expect(outcome.trace == "Fokus bekräftat efter 2 läsningar. Zoner: 2 flyttade, 1 redan på plats, 1 kvar efter handflytt.")
    }

    @Test func unconfirmedFocusIsSaidWithoutClaimingWhere() {
        let outcome = SwitchOutcome(focus: .unconfirmed(reads: 9, answered: true), zones: ZoneOutcome())
        #expect(outcome.warning == "Fokus kunde inte bekräftas.")
        #expect(outcome.needsAttention)
        #expect(outcome.trace == "Fokus obekräftat efter 9 läsningar, appen svarade men var inte främst. Zoner: inga att placera.")
        let silent = SwitchOutcome(focus: .unconfirmed(reads: 1, answered: false), zones: ZoneOutcome())
        #expect(silent.warning == "Fokus kunde inte bekräftas.")
        #expect(silent.trace == "Fokus obekräftat efter 1 läsning, appen svarade inte. Zoner: inga att placera.")
        let refused = SwitchOutcome(focus: .refused, zones: ZoneOutcome())
        #expect(refused.warning == "Fokus kunde inte bekräftas.")
        #expect(refused.trace == "Fönstret som skulle få fokus gick inte att aktivera. Zoner: inga att placera.")
    }

    @Test func refusedWaitingAndUnusableZonesAreCounted() {
        var zones = ZoneOutcome()
        zones.placed = 1
        zones.refused = 1
        zones.waiting = 2
        zones.unusable = 1
        let outcome = SwitchOutcome(focus: .confirmed(reads: 1), zones: zones)
        #expect(outcome.warning == "1 fönster kunde inte placeras i sin zon. "
            + "2 fönster är minimerade eller dolda och väntar på sina zoner. "
            + "1 fönster har en zon på en skärm eller i en layout som inte finns nu.")
        #expect(outcome.needsAttention)
        #expect(outcome.trace == "Fokus bekräftat efter 1 läsning. "
            + "Zoner: 1 flyttad, 1 nekad, 2 väntar, 1 utan skärm eller layout.")
    }

    /// A window that the user has minimized is said, but it is no failure.
    @Test func waitingAloneIsSaidWithoutAWarning() {
        var zones = ZoneOutcome()
        zones.waiting = 1
        let outcome = SwitchOutcome(focus: .nothingToFocus, zones: zones)
        #expect(outcome.warning == "1 fönster är minimerat eller dolt och väntar på sin zon.")
        #expect(!outcome.needsAttention)
        #expect(outcome.trace == "Inget fönster att ge fokus. Zoner: 1 väntar.")
    }

    @Test func newInputIsNamedAsTheReason() {
        var skipped = ZoneOutcome()
        skipped.skipped = true
        let early = SwitchOutcome(focus: .interrupted, zones: skipped)
        #expect(early.warning == "Ny inmatning avbröt bytet innan fokus och zoner var klara.")
        #expect(early.needsAttention)
        #expect(early.trace == "Fokus avbröts av ny inmatning. Zoner: hoppades över.")

        var late = ZoneOutcome()
        late.placed = 1
        late.interrupted = true
        let outcome = SwitchOutcome(focus: .confirmed(reads: 1), zones: late)
        #expect(outcome.warning == "Ny inmatning avbröt placeringen i zoner.")
        #expect(outcome.trace == "Fokus bekräftat efter 1 läsning. Zoner: 1 flyttad, avbrutet av ny inmatning.")
    }

    @Test func textsUseNoDashes() {
        var zones = ZoneOutcome()
        zones.placed = 3
        zones.refused = 2
        zones.waiting = 1
        zones.unusable = 2
        zones.interrupted = true
        for focus in Self.everyFocus {
            let outcome = SwitchOutcome(focus: focus, zones: zones)
            for text in [outcome.warning ?? "", outcome.trace] {
                #expect(!text.contains("\u{2013}") && !text.contains("\u{2014}"))
            }
        }
    }

    // MARK: - The assistant's reply and notice

    @Test func assistantNoticeKeepsTheWarningAndTheReplyAddsTheTrace() {
        var zones = ZoneOutcome()
        zones.refused = 1
        let outcome = SwitchOutcome(focus: .unconfirmed(reads: 9, answered: true), zones: zones)
        let report = AssistantSwitchReport(summary: "Bytte från Kod till Skriva.", outcome: outcome)
        #expect(report.text == "Bytte från Kod till Skriva. Fokus kunde inte bekräftas. "
            + "1 fönster kunde inte placeras i sin zon.")
        #expect(report.kind == .warning)
        #expect(report.reply == report.text + " Förlopp: " + outcome.trace)
    }

    @Test func assistantNoticeStaysNeutralAfterACleanSwitch() {
        var zones = ZoneOutcome()
        zones.placed = 3
        let outcome = SwitchOutcome(focus: .confirmed(reads: 1), zones: zones)
        let report = AssistantSwitchReport(summary: "Bytte från Kod till Skriva.", outcome: outcome)
        #expect(report.text == "Bytte från Kod till Skriva.")
        #expect(report.kind == .neutral)
        #expect(report.reply == "Bytte från Kod till Skriva. Förlopp: Fokus bekräftat efter 1 läsning. Zoner: 3 flyttade.")
    }

    @Test func assistantReportWithoutAnOutcomeSaysOnlyTheSummary() {
        let report = AssistantSwitchReport(summary: "Bytte från Kod till Skriva.", outcome: nil)
        #expect(report.text == "Bytte från Kod till Skriva.")
        #expect(report.reply == report.text)
        #expect(report.kind == .neutral)
    }

    /// An arrangement places the windows itself afterwards, so the switch adds only its trace.
    @Test func anArrangementAddsOnlyTheTrace() {
        var zones = ZoneOutcome()
        zones.refused = 1
        let outcome = SwitchOutcome(focus: .refused, zones: zones)
        let report = AssistantSwitchReport(trace: outcome)
        #expect(report.text.isEmpty && report.kind == .neutral)
        #expect(report.suffix == " Förlopp vid bytet: " + outcome.trace)
        #expect(AssistantSwitchReport(trace: nil).suffix.isEmpty)
    }

    /// The switch's own warning about windows that it left as they were is also replaced by the assistant's notice.
    @Test func windowsThatWereNotHiddenOrShownAreSaidToo() {
        let clean = SwitchOutcome(focus: .confirmed(reads: 1), zones: ZoneOutcome())
        let report = AssistantSwitchReport(summary: "Bytte från Kod till Skriva.", outcome: clean, left: 2)
        #expect(report.text == "Bytte från Kod till Skriva. 2 fönster kunde inte döljas eller visas.")
        #expect(report.kind == .warning)
        let bare = AssistantSwitchReport(summary: "Bytte.", outcome: nil, left: 1)
        #expect(bare.text == "Bytte. 1 fönster kunde inte döljas eller visas." && bare.kind == .warning)
    }
}
