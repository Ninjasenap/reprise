import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

/// Synthetic apps and windows only. No socket, panel or desktop.
@MainActor
struct AssistantTests {
    private final class Window {}

    /// As a request that does not show the workspace.
    private func link(_ window: Window, to workspace: UUID, in group: WindowGroup<Window>) throws {
        try Desktop.linkAway(window, to: workspace, active: UUID(), zone: nil, group: group)
    }

    private func entry(_ name: String, _ id: String) -> AssistantApps.Entry {
        .init(name: name, bundleID: id, url: URL(fileURLWithPath: "/Applications/\(name).app"))
    }

    @Test func findsTheAppThatIsMeant() {
        let word = entry("Synthetic Word", "test.word"), pass = entry("Passwords", "test.pass")
        let notes = entry("Notes", "test.notes"), plus = entry("Notes Plus", "test.plus")
        let all = [word, pass, notes, plus]
        #expect(AssistantApps.match("word", in: all) == .found(word))
        #expect(AssistantApps.match("NOTES", in: all) == .found(notes))
        #expect(AssistantApps.match("test.plus", in: all) == .found(plus))
        #expect(AssistantApps.match("Passwords.app", in: all) == .found(pass))
        #expect(AssistantApps.match("note", in: all) == .several(["Notes", "Notes Plus"]))
        #expect(AssistantApps.match("missing", in: all) == .none && AssistantApps.match(".app", in: all) == .none)
    }

    /// OpenClaw is marked as a menu bar app but has ordinary windows while it is open.
    @Test func aMenuBarAppCountsWhileItHasAPlaceInTheDock() {
        var bar = entry("Synthetic Bar", "test.bar")
        bar.menuBar = true
        let notes = entry("Notes", "test.notes")
        let outside = AssistantApps.Entry(name: "Local", bundleID: "test.local", url: URL(fileURLWithPath: "/tmp/Local.app"))
        func names(_ running: [AssistantApps.Entry], _ saved: Set<String> = []) -> [String] {
            AssistantApps.available([bar, notes], running: running, saved: saved).map(\.name)
        }
        #expect(names([]) == ["Notes"] && names([], ["test.bar"]) == ["Notes", "Synthetic Bar"])
        #expect(names([entry("Synthetic Bar", "Test.Bar"), outside]) == ["Local", "Notes", "Synthetic Bar"])
    }

    @Test func severalWindowsOfOneAppNeedANumberEach() {
        #expect(AppDelegate.distinct([("test.a", nil), ("test.b", nil)]))
        #expect(AppDelegate.distinct([("test.a", 1), ("Test.A", 2)]))
        #expect(!AppDelegate.distinct([("test.a", 1), ("Test.A", 1)]))
        #expect(!AppDelegate.distinct([("test.a", 1), ("test.a", nil)]))
    }

    @Test func aWindowNumberIsNeverReused() {
        var numbers = AssistantNumbers<Window>()
        let first = Window(), second = Window(), third = Window()
        #expect(numbers.assign([first, second]) { $0 === $1 } == [1, 2])
        #expect(numbers.assign([third, second]) { $0 === $1 } == [3, 2])
        #expect(numbers[1] == nil && numbers[2] === second)
        #expect(numbers.assign([first]) { $0 === $1 } == [4])
    }

    @Test func zonesAreDescribedByColumnAndRow() throws {
        let template = try ZoneTemplate(name: "Test", widths: [20, 30, 30, 20], heights: [[60, 40], [100], [50, 50], [100]])
        let area = CGRect(x: 100, y: 50, width: 1_000, height: 500)
        let zones = AssistantZone.all(template, in: area)
        #expect(zones.map(\.number) == Array(1...6))
        #expect(zones.map(\.column) == [1, 2, 3, 4, 1, 3] && zones.map(\.row) == [1, 1, 1, 1, 2, 2])
        // The lower left zone, counted from the top.
        #expect(AssistantZone.place(zones[4].frame, in: area) == ["x": 0, "y": 300, "width": 200, "height": 200])
        #expect(AssistantZone.covered(by: zones[4].frame, of: zones) == [5])
        #expect(AssistantZone.covered(by: area, of: zones) == Array(1...6))
    }

    @Test func aWindowThatDoesNotFitIsReported() {
        let zone = CGRect(x: 0, y: 0, width: 300, height: 400)
        #expect(AssistantZone.misfit("One", frame: zone.insetBy(dx: 1, dy: 1), number: 2, zone: zone) == nil)
        // A terminal shows whole rows only.
        #expect(AssistantZone.misfit("One", frame: CGRect(x: 0, y: -6, width: 303, height: 406), number: 2, zone: zone) == nil)
        let wide = AssistantZone.misfit("One", frame: CGRect(x: 0, y: 0, width: 500, height: 400), number: 2, zone: zone)
        #expect(wide?.contains("500 × 400") == true && wide?.contains("minsta storlek") == true)
        let moved = AssistantZone.misfit("One", frame: zone.offsetBy(dx: 50, dy: 0), number: 2, zone: zone)
        #expect(moved != nil && moved?.contains("minsta storlek") == false)
    }

    @Test func isOffAndCarefulUntilTheUserDecides() throws {
        let name = "test.assistant.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let control = AssistantControl(defaults: defaults)
        #expect(!control.enabled && !control.listening && control.autonomy == .idle)
        control.setEnabled(true)
        control.setAutonomy(.ask)
        let next = AssistantControl(defaults: defaults)
        #expect(next.enabled && next.autonomy == .ask)
        defaults.set("everything", forKey: AssistantControl.autonomyKey)
        #expect(next.autonomy == .idle)
    }

    /// The app unlinks before it minimizes, so the rule for minimized windows finds nothing to end.
    @Test func aWindowThatAnAssistantUnlinksIsNotUnlinkedTwice() throws {
        let group = WindowGroup<Window>(), window = Window(), a = UUID(), b = UUID()
        try link(window, to: a, in: group)
        try link(window, to: b, in: group)
        #expect(try group.unlink(window, from: a))
        #expect(Desktop.minimizedOutcome(of: window, in: a, group: group, reserved: false, ended: false,
                                         minimized: { true }, hidden: { false }) == .ignored)
        #expect(group.isMember(window, of: b))
    }

    @Test func anOldAnswerNeverReplacesANewerOutcome() {
        let control = AssistantControl(), first = UUID(), second = UUID()
        control.outcome = .init(id: first, client: "x", state: .asking, text: "")
        control.outcome = .init(id: second, client: "x", state: .working, text: "")
        control.settle(first, .expired, "late")
        #expect(control.outcome?.state == .working)
        control.settle(second, .done, "ok")
        #expect(control.outcome?.state == .done && control.outcome?.text == "ok")
    }

    @Test func aWindowCanBeLinkedToAWorkspaceThatIsNotActive() throws {
        let group = WindowGroup<Window>(), window = Window(), a = UUID(), b = UUID()
        try link(window, to: b, in: group)
        #expect(group.isMember(window, of: b) && !group.isMember(window, of: a))
        try link(window, to: a, in: group)
        try link(window, to: a, in: group)
        #expect(group.isMember(window, of: a) && group.isMember(window, of: b))
    }
}
