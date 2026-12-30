import AppKit
import Testing
@testable import RepriseApp

/// How a start was made and what it shows by itself. The events are made here and sent to nobody.
@MainActor
struct StartKindTests {
    /// The event that macOS sends to an app when it opens it, with or without a note on how.
    private func event(_ id: AEEventID = AEEventID(kAEOpenApplication), how: AEKeyword? = nil) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: id,
                                           targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        if let how { event.setParam(NSAppleEventDescriptor(enumCode: how), forKeyword: keyAEPropData) }
        return event
    }

    @Test func macOSMarksTheEventThatOpensALoginItem() {
        #expect(StartKind.loginItem(event(how: keyAELaunchedAsLogInItem)))
        // Opened by the user, opened as a service, and no event at all.
        #expect(!StartKind.loginItem(event()))
        #expect(!StartKind.loginItem(event(how: keyAELaunchedAsServiceItem)))
        #expect(!StartKind.loginItem(nil))
        // The mark counts only in the event that opens the app.
        #expect(!StartKind.loginItem(event(AEEventID(kAEReopenApplication), how: keyAELaunchedAsLogInItem)))
        #expect(!StartKind.loginItem(event(AEEventID(kAEQuitApplication), how: keyAELaunchedAsLogInItem)))
    }

    @Test func aStartAtLoginIsAsQuietAsOneThatAsksForIt() {
        #expect(StartKind.quiet(arguments: ["Reprise"], event: event(how: keyAELaunchedAsLogInItem)))
        #expect(StartKind.quiet(arguments: ["Reprise", "--quiet"], event: event()))
        #expect(StartKind.quiet(arguments: ["Reprise", "--quiet"], event: nil))
        #expect(!StartKind.quiet(arguments: ["Reprise"], event: event()))
        #expect(!StartKind.quiet(arguments: ["Reprise"], event: nil))
        #expect(!StartKind.quiet(arguments: ["Reprise", "-NSDocumentRevisionsDebugMode", "YES"], event: event()))
    }

    @Test func theDialOpensByItselfOnlyAtAStartThatSomebodyIsLookingAt() {
        #expect(StartRules.opensDial(askedForAccess: false, askedAtStart: false, quiet: false))
        // At login and with `--quiet` nobody has asked to see Reprise.
        #expect(!StartRules.opensDial(askedForAccess: false, askedAtStart: false, quiet: true))
        // The dial would cover the system's request for window control, or lie on top of an answer just given.
        #expect(!StartRules.opensDial(askedForAccess: true, askedAtStart: false, quiet: false))
        #expect(!StartRules.opensDial(askedForAccess: false, askedAtStart: true, quiet: false))
    }

    @Test func openingRepriseOnceMoreLeadsToWhateverWaitsForAnAnswer() {
        typealias Rules = StartRules
        for working in [false, true] {
            for dial in [false, true] {
                for palette in [false, true] {
                    // A question at start comes forward, and so does a dialog. Also before the list is open.
                    #expect(Rules.reopen(questionWaits: true, working: working, dialogOpen: false, dialOpen: dial,
                                         paletteOpen: palette) == .question)
                    #expect(Rules.reopen(questionWaits: false, working: working, dialogOpen: true, dialOpen: dial,
                                         paletteOpen: palette) == .dialog)
                }
            }
        }
        // Otherwise the dial, once Reprise works and unless the dial or the search is open already.
        #expect(Rules.reopen(questionWaits: false, working: true, dialogOpen: false, dialOpen: false, paletteOpen: false) == .dial)
        #expect(Rules.reopen(questionWaits: false, working: true, dialogOpen: false, dialOpen: true, paletteOpen: false) == .nothing)
        #expect(Rules.reopen(questionWaits: false, working: true, dialogOpen: false, dialOpen: false, paletteOpen: true) == .nothing)
        // A start that has not opened its list has no dial to show.
        #expect(Rules.reopen(questionWaits: false, working: false, dialogOpen: false, dialOpen: false, paletteOpen: false) == .nothing)
    }
}
