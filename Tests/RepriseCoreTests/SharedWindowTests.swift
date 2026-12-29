import CoreGraphics
import Foundation
@testable import RepriseCore
import Testing

@MainActor
struct SharedWindowTests {
    private enum Fault: Error { case commit }
    private final class Window { var minimized = false }

    private let group = WindowGroup<Window>()
    private let a = UUID(), b = UUID(), c = UUID()

    private func go(to id: UUID, fail: Bool = false) throws {
        try group.transitionBatched(to: id, read: { $0.minimized }, begin: { window, hide in
            window.minimized = hide
            return {}
        }, write: { $0.minimized = $1 }, commit: { if fail { throw Fault.commit } })
    }

    @Test func sharingKeepsOneOwnerAndListsTheWindowOnce() throws {
        let window = Window()
        group.bind(window, to: a)
        try group.setShared(window, with: b, true, in: a)
        try group.setShared(window, with: b, true, in: a)
        #expect(group.owner(of: window) == a && group.shares(of: window) == [b])
        #expect(group.all.count == 1)
        #expect(group.windows(in: a).count == 1 && group.windows(in: b).isEmpty)
        #expect(group.members(in: a).count == 1 && group.members(in: b).count == 1)
        #expect(group.visibleWindows(in: b).count == 1 && group.visibleWindows(in: c).isEmpty)
    }

    @Test func onlyChosenWorkspacesShowTheWindow() throws {
        let window = Window()
        group.bind(window, to: a)
        try group.setShared(window, with: b, true, in: a)
        try go(to: b)
        #expect(!window.minimized)
        try go(to: c)
        #expect(window.minimized)
        try go(to: b)
        #expect(!window.minimized && group.unowned(window))
        #expect(throws: Fault.self) { try go(to: c, fail: true) }
        #expect(!window.minimized)
        try group.setShared(window, with: b, false, in: a)
        try go(to: b)
        #expect(window.minimized)
        try go(to: a)
        #expect(!window.minimized)
    }

    @Test func manualMinimizationIsNeverUndoneInASharedWorkspace() throws {
        let window = Window()
        group.bind(window, to: a)
        try group.setShared(window, with: b, true, in: a)
        window.minimized = true
        for id in [b, c, b, a] { try go(to: id) }
        #expect(window.minimized)
    }

    @Test func sharedWindowCannotMovePinOrChangeOwner() throws {
        let window = Window()
        group.bind(window, to: a)
        try group.setShared(window, with: b, true, in: a)
        group.bind(window, to: b)
        #expect(group.owner(of: window) == a)
        #expect(throws: WindowGroup<Window>.Failure.invalidPin) { try group.setPinned(window, true, in: a) }
        #expect(throws: WindowGroup<Window>.Failure.invalidMove) {
            try group.move(window, from: a, to: b, read: { $0.minimized }, write: { $0.minimized = $1 })
        }
        #expect(!window.minimized && !group.isPinned(window))
    }

    @Test func aNewLinkNeedsALinkedSettledUnpinnedWindow() throws {
        let window = Window(), unlinked = Window()
        group.bind(window, to: a)
        for (handle, target, source) in [(unlinked, b, a), (window, a, a), (window, c, b)] {
            #expect(throws: WindowGroup<Window>.Failure.invalidShare) {
                try group.setShared(handle, with: target, true, in: source)
            }
        }
        try group.setPinned(window, true, in: a)
        #expect(throws: WindowGroup<Window>.Failure.invalidShare) {
            try group.setShared(window, with: b, true, in: a)
        }
        try group.setPinned(window, false, in: a)
        try go(to: c)
        #expect(throws: WindowGroup<Window>.Failure.invalidShare) {
            try group.setShared(window, with: b, true, in: a)
        }
        #expect(group.shares(of: window).isEmpty)
    }

    @Test func anyLinkedWorkspaceCanAddAnother() throws {
        let window = Window()
        group.bind(window, to: a)
        try group.setShared(window, with: b, true, in: a)
        try group.setShared(window, with: c, true, in: b)
        #expect(group.owner(of: window) == a && group.shares(of: window) == [b, c])
    }

    @Test func everyLinkedWorkspaceHasItsOwnZone() throws {
        let window = Window()
        func zone(_ index: Int) throws -> SharedZone {
            try #require(SharedZone(display: "D", template: .preset(.halves), index: index))
        }
        group.bind(window, to: a)
        // A window on one workspace has a zone too.
        try group.setZone(zone(0), for: window, in: a)
        #expect(throws: WindowGroup<Window>.Failure.invalidShare) { try group.setZone(zone(1), for: window, in: b) }
        try group.setShared(window, with: b, true, in: a)
        try group.setZone(zone(1), for: window, in: b)
        #expect(try group.zone(of: window, in: a) == zone(0) && group.zone(of: window, in: b) == zone(1))
        try group.setShared(window, with: b, false, in: a)
        #expect(try group.zone(of: window, in: b) == nil && group.zone(of: window, in: a) == zone(0))
        group.detach(window)
        group.bind(window, to: a)
        #expect(group.zone(of: window, in: a) == nil)
    }

    // MARK: Unlinking one workspace

    @Test func unlinkingWhereTheWindowWasFirstLinkedKeepsTheOthers() throws {
        let window = Window()
        let zone = try #require(SharedZone(display: "D", template: .preset(.halves), index: 1))
        group.bind(window, to: a)
        for id in [b, c] { try group.setShared(window, with: id, true, in: a) }
        for id in [a, b, c] { try group.setZone(zone, for: window, in: id) }
        group.touch(window, in: c)
        #expect(try group.unlink(window, from: a))
        // The workspace where the window was used last takes over.
        #expect(group.owner(of: window) == c && group.shares(of: window) == [b])
        #expect(group.zone(of: window, in: a) == nil && group.zone(of: window, in: b) == zone)
        #expect(group.members(in: a).isEmpty)
        #expect(try !group.unlink(window, from: a))

        try go(to: a)
        #expect(window.minimized)
        try go(to: b)
        #expect(!window.minimized)
        #expect(try group.unlink(window, from: b))
        #expect(try group.unlink(window, from: c))
        #expect(group.all.isEmpty)
    }

    @Test func aPinnedWindowIsNotUnlinked() throws {
        let window = Window()
        group.bind(window, to: a)
        try group.setPinned(window, true, in: a)
        #expect(throws: WindowGroup<Window>.Failure.invalidPin) { try group.unlink(window, from: a) }
        #expect(group.owner(of: window) == a)
    }

    // MARK: Remembered windows

    @Test func anUnlinkedWindowReturnsOnlyWithItsWorkspace() throws {
        let window = Window()
        group.remember(window, in: [a])
        #expect(group.owner(of: window) == nil && group.linked.isEmpty)
        #expect(group.members(in: a).isEmpty && group.visibleWindows(in: a).isEmpty)
        #expect(group.present(in: a).count == 1)
        try go(to: b)
        #expect(window.minimized)
        try go(to: c)
        #expect(window.minimized)
        try go(to: a)
        #expect(!window.minimized && group.unowned(window))
    }

    @Test func aWindowWithoutAWorkspaceReturnsOnlyAtQuit() throws {
        let window = Window()
        group.remember(window, in: [])
        for id in [b, a, c] {
            try go(to: id)
            #expect(window.minimized)
        }
        #expect(group.releaseAll(read: { $0.minimized }, write: { $0.minimized = $1 }) == 0)
        #expect(!window.minimized)
    }

    @Test func windowsTheUserMinimizedStayMinimized() throws {
        let window = Window()
        group.remember(window, in: [a])
        window.minimized = true
        for id in [b, a] { try go(to: id) }
        #expect(window.minimized)
        #expect(group.releaseAll(read: { $0.minimized }, write: { $0.minimized = $1 }) == 0)
        #expect(window.minimized)
    }

    @Test func linkingARememberedWindowEndsEveryOtherMemory() throws {
        let window = Window()
        group.remember(window, in: [a, b])
        try group.recover(window, in: a, pin: false)
        #expect(group.owner(of: window) == a && group.shares(of: window).isEmpty && group.all.count == 1)
        // It must not stay in view in a workspace where it was only seen.
        #expect(!group.isPresent(window, in: b) && group.isPresent(window, in: a))
        group.remember(window, in: [c])
        #expect(!group.isPresent(window, in: c))
    }

    @Test func anUnlinkedWindowBelongsOnlyWhereItWasLastBroughtForward() throws {
        let window = Window()
        #expect(!group.hasPlace(window))
        group.remember(window, in: [])
        #expect(!group.hasPlace(window) && group.unlinked.count == 1)
        group.remember(window, in: [a])
        group.remember(window, in: [b])
        #expect(group.hasPlace(window) && group.isPresent(window, in: b) && !group.isPresent(window, in: a))
        try go(to: b)
        #expect(!window.minimized)
        try go(to: a)
        #expect(window.minimized)
    }

    @Test func aRemovedWorkspacesRememberedWindowsFollowToAnother() throws {
        let window = Window()
        group.remember(window, in: [a])
        try go(to: b)
        group.moveRemembered(from: a, to: c)
        #expect(!group.isPresent(window, in: a))
        try go(to: c)
        #expect(!window.minimized)
    }

    @Test func forgettingKeepsWindowsThatRepriseStillHasToReturn() throws {
        let visible = Window(), hidden = Window(), linked = Window()
        group.bind(linked, to: a)
        group.remember(hidden, in: [a])
        try go(to: b)
        group.remember(visible, in: [b])
        group.forgetRemembered()
        #expect(!group.isTracked(visible) && group.isTracked(hidden) && group.isTracked(linked))
        try go(to: a)
        #expect(!hidden.minimized)
        group.forgetRemembered()
        #expect(!group.isTracked(hidden) && group.isTracked(linked))
    }

    @Test(arguments: [true, false])
    func anUnlinkedWindowNeverStopsASwitch(_ batched: Bool) throws {
        let stubborn = Window(), other = Window(), linked = Window()
        group.remember(stubborn, in: [a])
        group.remember(other, in: [a])
        group.bind(linked, to: a)
        var committed = false
        try group.transitionBatched(to: b, read: { $0.minimized }, begin: { window, hide in
            if window === stubborn, !batched { throw Fault.commit }
            if window !== stubborn { window.minimized = hide }
            return { if window === stubborn { throw Fault.commit } }
        }, write: { $0.minimized = $1 }, commit: { committed = true })
        #expect(committed && other.minimized && linked.minimized && !stubborn.minimized)
        #expect(group.skipped.count == 1 && group.skipped.first === stubborn)
        // Not tried again until its workspace has been visited, or the user has brought it forward elsewhere.
        try go(to: c)
        #expect(!stubborn.minimized && group.skipped.isEmpty)
        group.remember(stubborn, in: [c])
        try go(to: b)
        #expect(stubborn.minimized)
        group.remember(stubborn, in: [a])
        try go(to: a)
        try go(to: b)
        #expect(stubborn.minimized)
        #expect(group.releaseAll(read: { $0.minimized }, write: { $0.minimized = $1 }) == 0)
        #expect(!stubborn.minimized)
    }

    @Test func aLinkedWindowThatFailsStillRollsEverythingBack() throws {
        let linked = Window(), guest = Window()
        group.remember(guest, in: [a])
        group.bind(linked, to: a)
        #expect(throws: Fault.self) {
            try group.transitionBatched(to: b, read: { $0.minimized }, begin: { window, hide in
                if window === linked { throw Fault.commit }
                window.minimized = hide
                return {}
            }, write: { $0.minimized = $1 }, commit: {})
        }
        #expect(!linked.minimized && !guest.minimized && group.unowned(guest))
    }

    private func use(_ window: Window, in id: UUID) {
        group.rememberFocus(in: id, belongs: { _ in true }, focused: { window })
    }

    @Test func focusInOneWorkspaceKeepsTheOtherWorkspacesOrder() throws {
        let shared = Window(), last = Window()
        group.bind(shared, to: a)
        try group.setShared(shared, with: b, true, in: a)
        group.bind(last, to: b)
        try go(to: b)
        use(last, in: b)
        try go(to: a)
        use(shared, in: a)
        #expect(group.all.first === shared)
        try go(to: b)
        #expect(group.members(in: b).first === last)
        // Already first globally, but not yet in this workspace.
        use(shared, in: b)
        #expect(group.members(in: b).first === shared)
        group.touch(last, in: b)
        #expect(group.members(in: b).first === last && group.members(in: a).first === shared)
    }

    @Test func sharingIsNotUseAndResharingForgetsOldFocus() throws {
        let shared = Window(), last = Window()
        group.bind(last, to: b)
        group.bind(shared, to: a)
        try group.setShared(shared, with: b, true, in: a)
        #expect(group.members(in: b).first === last)
        group.touch(shared, in: b)
        #expect(group.members(in: b).first === shared)
        try group.setShared(shared, with: b, false, in: a)
        try group.setShared(shared, with: b, true, in: a)
        #expect(group.members(in: b).first === last)
    }

    @Test func membersMatchTheGlobalOrderWithoutSharing() throws {
        let first = Window(), second = Window(), recovered = Window()
        group.bind(first, to: a)
        group.bind(second, to: a)
        try group.recover(recovered, in: a, pin: false)
        func matches() -> Bool { group.members(in: a).elementsEqual(group.windows(in: a), by: ===) }
        #expect(matches())
        for window in [recovered, first, second] {
            group.touch(window, in: a)
            #expect(matches() && group.members(in: a).first === window)
        }
        group.bind(first, to: b)
        group.bind(first, to: a)
        #expect(matches() && group.members(in: a).first === first)
    }

    private let area = CGRect(x: 100, y: 0, width: 1000, height: 800)

    @Test func destinationRequiresTheSameDisplayAndStructure() throws {
        let halves = ZoneTemplate.preset(.halves)
        let zone = try #require(SharedZone(display: "D", template: halves, index: 1))
        #expect(zone.destination(display: "D", template: halves, area: area)
            == CGRect(x: 600, y: 0, width: 500, height: 800))
        #expect(zone.destination(display: "E", template: halves, area: area) == nil)
        #expect(zone.destination(display: nil, template: halves, area: area) == nil)
        #expect(zone.destination(display: "D", template: .preset(.thirds), area: area) == nil)
        #expect(zone.destination(display: "D", template: halves, area: .zero) == nil)
        for index in [-1, 2] { #expect(SharedZone(display: "D", template: halves, index: index) == nil) }
        #expect(SharedZone(display: nil, template: halves, index: 0) == nil)
    }

    @Test func theZoneNumberFollowsNewProportions() throws {
        let saved = try ZoneTemplate(name: "A", widths: [50, 50], heights: [[50, 50], [100]])
        let wider = try ZoneTemplate(name: "B", widths: [30, 70], heights: [[50, 50], [100]])
        let moved = try ZoneTemplate(name: "C", widths: [50, 50], heights: [[100], [50, 50]])
        let zone = try #require(SharedZone(display: "D", template: saved, index: 1))
        #expect(zone.destination(display: "D", template: wider, area: area)
            == CGRect(x: 400, y: 0, width: 700, height: 800))
        // The same number of zones in other columns is another structure.
        #expect(zone.destination(display: "D", template: moved, area: area) == nil)
    }

    @Test func aQuickLayoutZoneKeepsItsOwnLayout() throws {
        let halves = ZoneTemplate.preset(.halves)
        let zone = try #require(SharedZone(display: "D", template: halves, index: 0, fixed: true))
        #expect(zone.destination(display: "D", template: .preset(.thirds), area: area)
            == CGRect(x: 100, y: 0, width: 500, height: 800))
        #expect(zone.destination(display: "E", template: halves, area: area) == nil)
    }
}
