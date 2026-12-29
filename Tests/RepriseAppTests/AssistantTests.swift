import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// Synthetic apps and windows only. No socket, panel or desktop.
@MainActor
struct AssistantTests {
    private final class Window {}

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
        try group.assign(window, to: b)
        #expect(group.isMember(window, of: b) && !group.isMember(window, of: a))
        try group.assign(window, to: a)
        try group.assign(window, to: a)
        #expect(group.isMember(window, of: a) && group.isMember(window, of: b))
    }
}
