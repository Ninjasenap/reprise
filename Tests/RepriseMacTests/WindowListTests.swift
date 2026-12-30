import ApplicationServices
import Testing
@testable import RepriseMac

/// What an app lists as its windows is not always a window. Finder lists the desktop there, as a scroll area
/// without a subrole that covers every display. Synthetic entries only. No app is asked.
struct WindowListTests {
    private struct Entry {
        let name: Int
        var status = AXError.success
        var role: Any? = kAXWindowRole
    }

    private final class Count { var asked: [Int] = [] }

    private let desktop = Entry(name: 9, role: kAXScrollAreaRole)

    private func windows(_ entries: [Entry], count: Count = Count()) throws -> [Int] {
        try ManagedWindow.windowsOnly(entries) { entry in
            count.asked.append(entry.name)
            return (entry.status, entry.role.map { $0 as AnyObject })
        }.map(\.name)
    }

    @Test func theDesktopIsNeverCountedAsAWindow() throws {
        #expect(try windows([Entry(name: 1), desktop]) == [1])
        #expect(try windows([desktop, Entry(name: 1), Entry(name: 2)]) == [1, 2])
        // An app with nothing but the desktop has no window, not one.
        #expect(try windows([desktop]).isEmpty)
        #expect(try windows([]).isEmpty)
        for role in [kAXApplicationRole, kAXSheetRole, kAXGroupRole, "", "axwindow"] {
            #expect(try windows([Entry(name: 1, role: role)]).isEmpty)
        }
    }

    /// The caller's own reads decide about such an entry, as they did before.
    @Test func anEntryThatDoesNotSayWhatItIsStays() throws {
        for status in [AXError.noValue, .attributeUnsupported, .invalidUIElement, .failure, .notImplemented] {
            #expect(try windows([Entry(name: 1, status: status, role: nil), Entry(name: 2)]) == [1, 2])
            // A value beside a failure says nothing.
            #expect(try windows([Entry(name: 1, status: status, role: kAXScrollAreaRole)]) == [1])
        }
        for role in [nil, true, 7, [kAXWindowRole]] as [Any?] {
            #expect(try windows([Entry(name: 1, role: role)]) == [1])
        }
    }

    /// Every further question would cost another timeout.
    @Test func anAppThatStopsAnsweringEndsTheLookAtOnce() {
        let count = Count()
        let entries = [Entry(name: 1), Entry(name: 2, status: .cannotComplete, role: nil), Entry(name: 3), desktop]
        #expect(throws: (any Error).self) { try windows(entries, count: count) }
        #expect(count.asked == [1, 2])
    }

    private func exact(_ listed: [Entry], members: [Int], count: Count = Count()) throws -> Bool {
        try ManagedWindow.exactWindows(listed, members: members, holds: { $0 == $1.name }, same: ==) { entry in
            count.asked.append(entry.name)
            return (entry.status, entry.role.map { $0 as AnyObject })
        }
    }

    @Test func theAllowlistMatchesTheWindowsOneToOne() throws {
        let count = Count()
        #expect(try exact([Entry(name: 1), Entry(name: 2)], members: [2, 1], count: count))
        // An app whose list holds only its known windows is asked nothing more.
        #expect(count.asked.isEmpty)
        #expect(try !exact([Entry(name: 1), Entry(name: 2)], members: [1]))
        #expect(try !exact([Entry(name: 1)], members: [1, 2]))
        #expect(try !exact([Entry(name: 1), Entry(name: 1)], members: [1]))
        #expect(try !exact([Entry(name: 1), Entry(name: 2)], members: [1, 1]))
        #expect(try !exact([Entry(name: 1), Entry(name: 3)], members: [1, 2]))
        #expect(try !exact([], members: []))
        #expect(try !exact([], members: [1]))
    }

    @Test func theDesktopDoesNotMakeAnAppLookLikeItHasAnotherWindow() throws {
        let count = Count()
        #expect(try exact([Entry(name: 1), desktop], members: [1], count: count))
        #expect(count.asked == [9])
        #expect(try exact([desktop, Entry(name: 1), Entry(name: 2)], members: [1, 2]))
        // The desktop alone is no window to match, and an allowlist is never empty.
        #expect(try !exact([desktop], members: []))
        #expect(try !exact([desktop], members: [1]))
        // An entry that does not say what it is may be a window.
        #expect(try !exact([Entry(name: 1), Entry(name: 2, status: .noValue, role: nil)], members: [1]))
    }

    /// Many windows are not a missing answer. Only a list beyond anything a person keeps open is refused.
    @Test func anAppWithManyWindowsStillAnswers() throws {
        for count in [0, 1, 64, 65, 200, ManagedWindow.windowLimit] { #expect(ManagedWindow.listable(count)) }
        #expect(!ManagedWindow.listable(ManagedWindow.windowLimit + 1))
        #expect(ManagedWindow.windowLimit >= 256)
        let many = (1...ManagedWindow.windowLimit).map { Entry(name: $0) }
        #expect(try windows(many).count == many.count)
        #expect(try exact(many, members: many.map(\.name)))
        #expect(try !exact(many + [Entry(name: 0)], members: many.map(\.name)))
    }

    /// What is read about the user's absence. Without an answer, nothing says that the user is away.
    @Test func theScreenIsReadAsLockedSomebodyElsesOrAsleep() {
        typealias Screen = ManagedWindow.Screen
        let locked = "CGSSessionScreenIsLocked", console = "kCGSSessionOnConsoleKey"
        #expect(ManagedWindow.screen(session: [console: true], displayAsleep: false) == Screen())
        #expect(ManagedWindow.screen(session: [console: true, locked: true], displayAsleep: false)
            == Screen(locked: true))
        #expect(ManagedWindow.screen(session: [console: false], displayAsleep: false) == Screen(elsewhere: true))
        #expect(ManagedWindow.screen(session: [console: true], displayAsleep: true) == Screen(asleep: true))
        #expect(ManagedWindow.screen(session: nil, displayAsleep: false) == Screen())
        #expect(ManagedWindow.screen(session: [:], displayAsleep: false) == Screen())
        #expect(ManagedWindow.screen(session: [locked: "yes", console: 0], displayAsleep: false) == Screen())
    }

    @Test func aTimeoutLeavesTheMatchUnknown() {
        let silent = Entry(name: 2, status: .cannotComplete, role: nil)
        #expect(throws: (any Error).self) { try exact([Entry(name: 1), silent], members: [1]) }
    }

    /// With the desktop in front there is something to tell the user: pick a window. That case reads differently from
    /// a window that is not available.
    @Test func whatIsInFrontButNoWindowHasAFailureOfItsOwn() {
        let unavailable = ManagedWindow.refusal(DragFocus.Rejection.unavailable)
        #expect(ManagedWindow.refusal(DragFocus.Rejection.notWindow) is ManagedWindow.NotAWindow)
        let others: [any Error] = [
            DragFocus.Rejection.unavailable, DragFocus.Rejection.unsupported, CancellationError(),
            VisibilitySample.Failure.invalidSample, VisibilitySample.Failure.notWindow,
        ]
        for other in others { #expect(!(ManagedWindow.refusal(other) is ManagedWindow.NotAWindow)) }
        #expect(ManagedWindow.NotAWindow().localizedDescription != unavailable.localizedDescription)
        #expect(ManagedWindow.refusal(DragFocus.Rejection.unsupported).localizedDescription
            != unavailable.localizedDescription)
        #expect(ManagedWindow.refusal(CancellationError()).localizedDescription == unavailable.localizedDescription)
    }
}
