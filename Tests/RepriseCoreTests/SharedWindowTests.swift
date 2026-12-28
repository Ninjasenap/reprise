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

    @Test func sharingRequiresTheOwnerAndASettledUnpinnedWindow() throws {
        let window = Window(), unlinked = Window()
        group.bind(window, to: a)
        for (handle, target, owner) in [(unlinked, b, a), (window, a, a), (window, c, b)] {
            #expect(throws: WindowGroup<Window>.Failure.invalidShare) {
                try group.setShared(handle, with: target, true, in: owner)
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

    @Test func zonesFollowMembershipAndDetachClearsEverything() throws {
        let window = Window()
        let zone = try #require(SharedZone(display: "D", template: .preset(.halves), index: 1))
        group.bind(window, to: a)
        #expect(throws: WindowGroup<Window>.Failure.invalidShare) {
            try group.setZone(zone, for: window, in: a, owner: a)
        }
        try group.setShared(window, with: b, true, in: a)
        try group.setShared(window, with: c, true, in: a)
        for id in [a, b, c] { try group.setZone(zone, for: window, in: id, owner: a) }
        #expect(throws: WindowGroup<Window>.Failure.invalidShare) {
            try group.setZone(zone, for: window, in: UUID(), owner: a)
        }
        try group.setShared(window, with: b, false, in: a)
        #expect(group.zone(of: window, in: b) == nil && group.zone(of: window, in: c) == zone)
        try group.setShared(window, with: c, false, in: a)
        #expect(group.zone(of: window, in: a) == nil)

        try group.setShared(window, with: b, true, in: a)
        try group.setZone(zone, for: window, in: b, owner: a)
        group.detach(window)
        group.bind(window, to: a)
        #expect(group.shares(of: window).isEmpty && group.zone(of: window, in: b) == nil)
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

    @Test func destinationRequiresTheSameDisplayAndLayout() throws {
        let area = CGRect(x: 100, y: 0, width: 1000, height: 800)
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
}
