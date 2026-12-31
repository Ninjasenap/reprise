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

    private func entry(_ name: String, _ id: String, folder: String = "/Applications") -> AssistantApps.Entry {
        .init(name: name, bundleID: id, url: URL(fileURLWithPath: "\(folder)/\(name).app"))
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

    @Test func aSharedIdentifierNeedsANameOrLocation() {
        let chat = entry("ChatGPT", "test.synthetic.shared", folder: "/Applications/Synthetic")
        let codex = entry("Codex", "Test.Synthetic.Shared", folder: "/Applications/Synthetic")
        let all = AssistantApps.available([chat], running: [chat, codex, codex], saved: [])
        #expect(all == [chat, codex])
        #expect(AssistantApps.match("test.synthetic.shared", in: all) == .several(["ChatGPT", "Codex"]))
        #expect(AssistantApps.match("ChatGPT", in: all) == .found(chat))
        #expect(AssistantApps.match("Codex", in: all) == .found(codex))
        #expect(AssistantApps.match("/Applications/Synthetic/CODEX.app", in: all) == .found(codex))
        #expect(AssistantApps.mentions("/Synthetic/Codex.app", codex))
        #expect(!AssistantApps.mentions("/Synthetic/Codex.app", chat))
        #expect(AppDelegate.assistantCatalogue("Codex", in: all)
            == "Codex (Test.Synthetic.Shared, /Applications/Synthetic/Codex.app)")
        #expect(AppDelegate.assistantCatalogue("", in: [chat]) == "ChatGPT (test.synthetic.shared)")
    }

    @Test func copiesWithTheSameNameAndIdentifierAreLabelledByLocation() {
        let first = entry("Twin", "test.twin.app")
        let second = AssistantApps.Entry(name: "TWIN", bundleID: "Test.Twin.app",
                                         url: URL(fileURLWithPath: "/Applications/Sub/Twin.app"))
        let copies = AssistantApps.distinct([first, second])
        let labels = ["Twin (/Applications/Twin.app)", "TWIN (/Applications/Sub/Twin.app)"]
        #expect(AssistantApps.labels(copies) == labels)
        #expect(AssistantApps.match("Twin", in: copies) == .several(labels))
        #expect(AssistantApps.match("test.twin.app", in: copies) == .several(labels))
        #expect(AssistantApps.match("/Applications/Sub/Twin.app", in: copies) == .found(second))

        // Exact location lookup keeps diacritics distinct instead of folding accented letters.
        let plain = entry("Cafe", "test.cafe")
        #expect(AssistantApps.match("/Applications/Café.app", in: [plain]) == .none)
        #expect(AssistantApps.match("/Applications/CAFE.app", in: [plain]) == .found(plain))
    }

    /// Two web apps from one site can show the same name, with a file each.
    @Test func appsThatShowTheSameNameAreCalledByTheirFiles() {
        func web(_ file: String, _ id: String, folder: String = "/Applications/Web") -> AssistantApps.Entry {
            .init(name: "Synthetic Post", bundleID: id, url: URL(fileURLWithPath: "\(folder)/\(file).app"))
        }
        let notes = entry("Notes", "test.notes")
        let all = AssistantApps.distinct([web("Synthetic Post", "test.web.one"), notes, web("Synthetic Post 1", "test.web.two")])
        #expect(all.map(\.name) == ["Synthetic Post", "Notes", "Synthetic Post 1"])
        #expect(all.map(\.shared) == [nil, nil, "Synthetic Post"] && all.map(\.bundleID) == ["test.web.one", "test.notes", "test.web.two"])
        // Each name that is shown finds its own app, and so does the identifier.
        #expect(AssistantApps.match("Synthetic Post", in: all) == .found(all[0]))
        #expect(AssistantApps.match("synthetic post 1.app", in: all) == .found(all[2]))
        #expect(AssistantApps.match("test.web.two", in: all) == .found(all[2]))
        #expect(AssistantApps.match("post", in: all) == .several(["Synthetic Post", "Synthetic Post 1"]))
        #expect(AssistantApps.distinct(all) == all)

        // Neither file has the name that is shown. That name still finds both, and the question tells them apart.
        let pair = AssistantApps.distinct([web("Post Work", "test.web.one"), web("Post Home", "test.web.two")])
        #expect(pair.map(\.name) == ["Post Work", "Post Home"] && pair.map(\.shared) == ["Synthetic Post", "Synthetic Post"])
        #expect(AssistantApps.match("Synthetic Post", in: pair) == .several(["Post Work", "Post Home"]))
        #expect(AssistantApps.match("Post Home", in: pair) == .found(pair[1]))
        #expect(AssistantApps.match("synthetic", in: pair) == .several(["Post Work", "Post Home"]))
        #expect(AssistantApps.mentions("synthetic", pair[0]) && AssistantApps.mentions("WORK", pair[0]))
        #expect(AssistantApps.mentions("web.one", pair[0]) && !AssistantApps.mentions("home", pair[0]))
    }

    /// The same file name in two folders. Only the identifier tells such apps apart.
    @Test func appsWithTheSameNameAndFileAreToldApartByIdentifier() {
        let first = AssistantApps.Entry(name: "Twin", bundleID: "test.twin.one", url: URL(fileURLWithPath: "/Applications/Twin.app"))
        let second = AssistantApps.Entry(name: "Twin", bundleID: "test.twin.two",
                                         url: URL(fileURLWithPath: "/Users/test/Applications/Twin.app"))
        let all = AssistantApps.distinct([first, second, entry("Notes", "test.notes"), entry("Twin Peaks", "test.peaks")])
        #expect(Array(all.prefix(2)) == [first, second])
        #expect(AssistantApps.match("Twin", in: all) == .several(["Twin (test.twin.one)", "Twin (test.twin.two)"]))
        #expect(AssistantApps.match("twi", in: all)
            == .several(["Twin (test.twin.one)", "Twin (test.twin.two)", "Twin Peaks"]))
        #expect(AssistantApps.match("test.twin.two", in: all) == .found(second))
        #expect(AssistantApps.labels([first, entry("Notes", "test.notes")]) == ["Twin", "Notes"])
        // Three that share a name, of which two also share a file, keep the name.
        let third = AssistantApps.Entry(name: "Twin", bundleID: "test.twin.three", url: URL(fileURLWithPath: "/Applications/Other.app"))
        #expect(AssistantApps.distinct([first, second, third]) == [first, second, third])
    }

    /// The names that are available can differ from the installed ones, when a running app shares a name.
    @Test func aRunningAppCanShareItsNameWithAnInstalledOne() {
        let installed = entry("Synthetic Post", "test.web.one")
        let running = AssistantApps.Entry(name: "Synthetic Post", bundleID: "test.web.two",
                                          url: URL(fileURLWithPath: "/tmp/Post Copy.app"))
        let all = AssistantApps.available([installed], running: [running], saved: [])
        #expect(all.map(\.name) == ["Post Copy", "Synthetic Post"] && all.map(\.bundleID) == ["test.web.two", "test.web.one"])
    }

    /// OpenClaw is marked as a menu bar app but has ordinary windows while it is open.
    @Test func aMenuBarAppCountsWhileItHasAPlaceInTheDock() {
        var bar = entry("Synthetic Bar", "test.bar")
        bar.menuBar = true
        let notes = entry("Notes", "test.notes")
        let outside = AssistantApps.Entry(name: "Local", bundleID: "test.local", url: URL(fileURLWithPath: "/tmp/Local.app"))
        func names(_ running: [AssistantApps.Entry], _ saved: Set<AppKey> = []) -> [String] {
            AssistantApps.available([bar, notes], running: running, saved: saved).map(\.name)
        }
        #expect(names([]) == ["Notes"] && names([], [.legacy("test.bar")]) == ["Notes", "Synthetic Bar"])
        #expect(names([entry("Synthetic Bar", "Test.Bar"), outside]) == ["Local", "Notes", "Synthetic Bar"])
    }

    @Test func aRunningOrSavedMenuBarAppDoesNotMakeItsSiblingAvailable() {
        var first = entry("First", "test.bar"), second = entry("Second", "Test.Bar")
        first.menuBar = true
        second.menuBar = true
        let installed = [first, second]
        #expect(AssistantApps.available(installed, running: [], saved: [.legacy("test.bar")]).isEmpty)
        #expect(AssistantApps.available(installed, running: [], saved: [second.appKey]) == [second])
        #expect(AssistantApps.available(installed, running: [first], saved: []) == [first])
        // An exact rule shadows a leftover legacy rule even for menu bar eligibility.
        #expect(AssistantApps.available([first], running: [], saved: [.legacy("test.bar"), second.appKey]).isEmpty)
    }

    @Test func severalWindowsOfOneAppNeedANumberEach() {
        let first = entry("One", "test.a").appKey, same = entry("One", "Test.A").appKey
        let copy = entry("Two", "test.a").appKey
        #expect(AppDelegate.distinct([(first, nil), (entry("Other", "test.b").appKey, nil)]))
        #expect(AppDelegate.distinct([(first, nil), (copy, nil)]))
        #expect(AppDelegate.distinct([(first, 1), (same, 2)]))
        #expect(!AppDelegate.distinct([(first, 1), (same, 1)]))
        #expect(!AppDelegate.distinct([(first, 1), (first, nil)]))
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
