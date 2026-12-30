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
}
