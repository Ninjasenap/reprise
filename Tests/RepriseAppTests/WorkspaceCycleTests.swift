import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct WorkspaceCycleTests {
    private final class Handle {
        let app: String
        init(_ app: String) { self.app = app }
    }

    private enum Rejected: Error { case window }

    @Test func orderVisitsEveryOtherSlotOnce() {
        #expect(WorkspaceCycle.order(count: 4, after: 2) == [3, 0, 1])
        #expect(WorkspaceCycle.order(count: 3, after: nil) == [0, 1, 2])
        #expect(WorkspaceCycle.order(count: 2, after: 5) == [0, 1])
        #expect(WorkspaceCycle.order(count: 1, after: 0).isEmpty)
        #expect(WorkspaceCycle.order(count: 0, after: nil).isEmpty)
    }

    @Test func advanceSkipsUnsuitableSlotsAndStopsResolvingAfterSuccess() {
        var resolved: [String] = [], activated: [String] = []
        let outcome = WorkspaceCycle.advance(
            ["current", "gone", "unsuitable", "next", "later"], after: 0, uninterrupted: { true },
            resolve: { slot -> String? in
                resolved.append(slot)
                return slot == "gone" || slot == "unsuitable" ? nil : slot
            },
            activate: { entry in
                activated.append(entry)
                return true
            })
        #expect(outcome == .activated)
        #expect(resolved == ["gone", "unsuitable", "next"])
        #expect(activated == ["next"])
    }

    @Test func unconfirmedActivationNeverTriesAnotherWindow() {
        var activated: [Int] = []
        let outcome = WorkspaceCycle.advance(
            [1, 2, 3], after: nil, uninterrupted: { true }, resolve: { slot -> Int? in slot },
            activate: { activated.append($0); return false })
        #expect(outcome == .unconfirmed && activated == [1])
    }

    @Test func raisedThenThrownActivationNeverTriesAnotherWindow() {
        var resolved: [Int] = [], raised: [Int] = []
        let outcome = WorkspaceCycle.advance(
            [1, 2, 3], after: nil, uninterrupted: { true },
            resolve: { slot -> Int? in resolved.append(slot); return slot },
            activate: { raised.append($0); throw Rejected.window })
        #expect(outcome == .unconfirmed && resolved == [1] && raised == [1])
    }

    @Test func interruptionDuringLookupPreventsActivation() {
        var current = true, attempts = 0
        let outcome = WorkspaceCycle.advance(
            [1, 2], after: nil, uninterrupted: { current },
            resolve: { slot -> Int? in current = false; return slot },
            activate: { _ in attempts += 1; return true })
        #expect(outcome == .interrupted && attempts == 0)
    }

    @Test func interruptionDuringActivationStopsTheCycle() {
        for result in [true, false, nil] as [Bool?] {
            var current = true, attempts = 0
            let outcome = WorkspaceCycle.advance(
                [1, 2], after: nil, uninterrupted: { current },
                resolve: { slot -> Int? in slot },
                activate: { _ in
                    attempts += 1
                    current = false
                    guard let result else { throw Rejected.window }
                    return result
                })
            #expect(outcome == .interrupted && attempts == 1)
        }
    }

    @Test func onlyCurrentOrNoSuitableWindowIsEmpty() {
        for slots in [[], [1], [1, 2]] {
            let outcome = WorkspaceCycle.advance(
                slots, after: slots.isEmpty ? nil : 0, uninterrupted: { true },
                resolve: { _ -> Int? in nil }, activate: { _ in true })
            #expect(outcome == .empty)
        }
    }

    @Test func mixedAppsAreExcludedUnlessTheOtherWindowIsPinned() throws {
        let active = UUID(), other = UUID()
        let group = WindowGroup<Handle>()
        let local = Handle("Mixed"), remote = Handle("Mixed"), pin = Handle("Pin"), own = Handle("Own")
        group.bind(local, to: active)
        group.bind(remote, to: other)
        group.bind(pin, to: other)
        group.bind(own, to: active)
        try group.setPinned(pin, true, in: other)
        func allows(_ app: String) -> Bool {
            group.cycleAllowsApplication(in: active) { $0.app == app }
        }
        #expect(!allows("Mixed"))
        #expect(allows("Pin") && allows("Own") && allows("Unlinked"))
        // Membership is read live, so a later change is honored at activation.
        group.bind(own, to: other)
        #expect(!allows("Own"))
        group.detach(remote)
        #expect(allows("Mixed"))
    }

    @Test func onlyVisibleRegularAppsAreEligible() {
        func eligible(_ policy: NSApplication.ActivationPolicy = .regular, hidden: Bool = false,
                      terminated: Bool = false, launched: Bool = true, own: Bool = false) -> Bool {
            WorkspaceCycle.eligible(policy: policy, hidden: hidden, terminated: terminated,
                                    launched: launched, own: own)
        }
        #expect(eligible())
        #expect(!eligible(.accessory) && !eligible(.prohibited))
        #expect(!eligible(hidden: true) && !eligible(terminated: true))
        #expect(!eligible(launched: false) && !eligible(own: true))
    }

    @Test func labelsShowLinkStateWithoutTitles() {
        #expect(WorkspaceCycle.label(1, app: "Editor", linked: true, pinned: false) == "1. Editor")
        #expect(WorkspaceCycle.label(2, app: "Editor", linked: true, pinned: true) == "2. Editor · Fäst")
        #expect(WorkspaceCycle.label(3, app: "Editor", linked: false, pinned: false) == "3. Editor · Ej kopplat")
    }

    @Test func submenuIsLazyAndRetainsItsSource() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppDelegate(testing: Desktop(directory: root))
        let menu = NSMenu()
        app.addCycleMenu(to: menu)
        #expect(menu.items.map(\.title) == ["Växla fönster på arbetsytan"])
        let list = try #require(menu.items.first?.submenu)
        #expect(list.items.isEmpty)
        #expect(list.delegate is WorkspaceCycleMenu)
        withExtendedLifetime(app) {}
    }
}
