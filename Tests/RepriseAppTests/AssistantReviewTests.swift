import AppKit
import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

/// What a question shows, who may read it and when a request acts, asks or is refused. Synthetic workspaces, links
/// and screens only. No socket of the app, no panel in view and no desktop.
@MainActor
struct AssistantReviewTests {
    private static let display = "11111111-2222-4333-8444-555555555555"
    private static let oldTab = "https://example.test/hemlig-tavla"
    private static let newTab = "https://example.test/ny-hemlighet"

    private func proposal(_ changes: String, in book: ProjectBook) throws -> ConfigurationProposal {
        try ConfigurationProposal.preview(Data(#"{"version":1,"revision":1,"changes":[\#(changes)]}"#.utf8),
                                          in: book, revision: 1)
    }

    /// Two workspaces. The first has a saved web page, a layout for one screen and a saved layout with a name.
    private func privateBook() throws -> ProjectBook {
        var book = try ProjectBook(names: ["Alfa", "Beta"])
        var options = ProjectOptions.empty
        options.resources = try ProjectResources(tabs: [Self.oldTab], chat: nil, document: nil)
        try options.setTemplate(ZoneTemplate(name: "Dolt rutnät", widths: [40, 60], rows: 1), display: Self.display)
        try book.setOptions(options, for: book.active)
        return book
    }

    private func question(_ effects: AssistantEffects, action: ControlRequest.Action = .undo,
                          client: String = "Syntet") -> AssistantControl.Question {
        .init(id: UUID(), request: ControlRequest(client: client, action: action, initiative: .agent),
              effects: effects, accept: "Genomför", key: "test")
    }

    private func read(_ control: AssistantControl) throws -> String {
        let latest = try #require(control.latestRequest)
        #expect(Set(latest.keys) == ["client", "state", "text"])
        return String(decoding: try JSONSerialization.data(withJSONObject: latest), as: UTF8.self)
    }

    // MARK: - What a client may read

    /// The fault: the text of the question was stored as the outcome, and `reprise_status` gave it to the client.
    @Test func whatAQuestionShowsNeverReachesTheClient() throws {
        let book = try privateBook(), id = book.active.uuidString
        let plan = try proposal(#"""
        {"op":"resources","id":"\#(id)","tabs":"\#(Self.newTab)"},
        {"op":"zones","id":"\#(id)","name":"Privat mall","widths":"30/70","rows":"1","display":"\#(Self.display)"}
        """#, in: book)
        let effects = AssistantEffects.configuring(client: "Syntet", proposal: plan, toggles: [])
        let secrets = ["hemlig-tavla", "ny-hemlighet", "Privat mall", "Dolt rutnät", Self.display]
        // The user is shown all of it, which is why none of it may leave.
        let shown = AssistantPrompt.Content(title: effects.title, permanent: effects.permanent, lines: effects.lines,
                                            accept: "Genomför").list
        for secret in secrets { #expect(shown.contains(secret), "The question should show \(secret)") }

        let control = AssistantControl()
        let asked = question(effects, action: .configure(changes: [], settings: .init(
            linkAutomatically: nil, unlinkMinimized: nil, reopenApps: nil)))
        #expect(control.ask(asked))
        #expect(control.outcome?.state == .asking && control.outcome?.text == AssistantControl.askingText)
        var texts = [try read(control)]
        control.withdraw(asked.id, .expired, AssistantControl.expiredText)
        #expect(control.question == nil && control.outcome?.state == .expired)
        texts.append(try read(control))

        let again = question(effects)
        #expect(control.ask(again))
        control.screenLocked()
        #expect(control.question == nil && control.outcome?.text == AssistantControl.lockedText)
        texts.append(try read(control))
        for text in texts {
            for secret in secrets + effects.lines.filter({ $0.count > 12 }) {
                #expect(!text.contains(secret), "A client could read \(secret)")
            }
        }
    }

    // MARK: - One question at a time

    @Test func anOpenQuestionIsNeverReplaced() throws {
        let control = AssistantControl()
        let first = question(.init(title: "Första frågan")), second = question(.init(title: "Andra frågan"), client: "Annan")
        #expect(control.ask(first))
        #expect(!control.ask(second))
        #expect(control.question?.id == first.id && control.question?.effects.title == "Första frågan")
        #expect(control.outcome?.id == first.id && control.outcome?.client == "Syntet")
        // An answer to the question that was refused does nothing.
        control.withdraw(second.id, .expired, "sent")
        #expect(control.question?.id == first.id && control.outcome?.state == .asking)
        control.closeQuestion()
        #expect(control.ask(second) && control.question?.id == second.id)
        control.closeQuestion()
    }

    private func decide(_ initiative: ControlRequest.Initiative = .agent, permanent: Bool = false,
                        autonomy: ControlAutonomy = .ask, idle: Double = 0, watching: Bool = false,
                        presence: AssistantGate.Presence = .here, asking: Bool = false,
                        declined: Bool = false) -> AssistantGate.Decision {
        AssistantGate.decide(initiative: initiative, permanent: permanent, autonomy: autonomy, idle: idle,
                             watching: watching, presence: presence, asking: asking, declined: declined)
    }

    @Test func aRequestThatNeedsAYesWaitsForTheOpenQuestion() {
        #expect(decide(asking: true) == .refuse(AssistantGate.waitingText))
        #expect(decide(.user, permanent: true, asking: true) == .refuse(AssistantGate.waitingText))
        #expect(AssistantGate.waitingText.contains("Inget har ändrats"))
        // What needs no yes is done as before, and the question stays for the user to answer.
        #expect(decide(.user, asking: true) == .act)
        #expect(decide(autonomy: .always, asking: true) == .act)
    }

    // MARK: - What needs a yes

    @Test func whatUndoRestoresIsDoneAtOnceWhenTheUserAsked() {
        for autonomy in ControlAutonomy.allCases { #expect(decide(.user, autonomy: autonomy) == .act) }
        #expect(decide(autonomy: .always) == .act)
        #expect(decide(autonomy: .idle, idle: ControlAutonomy.idleSeconds) == .act)
        #expect(decide(autonomy: .idle, idle: ControlAutonomy.idleSeconds, watching: true) == .ask)
        #expect(decide(autonomy: .idle, idle: 5) == .ask && decide(autonomy: .ask) == .ask)
        #expect(decide(declined: true) == .refuse(AssistantGate.declinedText))
        // The user's own wish is asked about again, also after a no.
        #expect(decide(.user, permanent: true, declined: true) == .ask)
    }

    @Test func whatCannotBeUndoneAlwaysNeedsAYes() {
        for initiative in ControlRequest.Initiative.allCases {
            for autonomy in ControlAutonomy.allCases {
                #expect(decide(initiative, permanent: true, autonomy: autonomy, idle: 10_000) == .ask)
            }
        }
    }

    @Test func onlyWhatUndoCannotRestoreCountsAsPermanent() throws {
        var book = try privateBook()
        let id = book.active.uuidString, other = book.projects[1].id
        var learning = ProjectOptions.empty
        learning.learning = true
        try book.setOptions(learning, for: other)

        // Undo puts all of these back, so none of them is a reason to ask.
        let restorable = try proposal(#"""
        {"op":"resources","id":"\#(id)","tabs":""},
        {"op":"rename","id":"\#(id)","name":"Gamma"},
        {"op":"layout","id":"\#(id)","layout":"thirds"},
        {"op":"forgetTemplate","id":"\#(id)","name":"Dolt rutnät"},
        {"op":"preferences","id":"\#(id)","highContrast":"true","dragModifier":"option"},
        {"op":"create","name":"Delta"}
        """#, in: book)
        #expect(AssistantEffects.losses(restorable).isEmpty)
        #expect(AssistantEffects.configuring(client: "Syntet", proposal: restorable, toggles: []).permanent.isEmpty)

        let off = try proposal(#"{"op":"preferences","id":"\#(other)","learning":"false"}"#, in: book)
        let lost = AssistantEffects.losses(off)
        #expect(lost.count == 1 && lost[0].contains("\"Beta\"") && lost[0].contains("historik raderas"))

        let removal = try proposal(#"{"op":"create","name":"Delta"},{"op":"remove","id":"\#(other)"}"#, in: book)
        let gone = AssistantEffects.configuring(client: "Syntet", proposal: removal, toggles: []).permanent
        #expect(gone.count == 1 && gone[0].contains("\"Beta\"") && gone[0].contains("tas bort"))
    }

    // MARK: - A yes applies to what was asked

    @Test func aYesAppliesOnlyToWhatTheQuestionDescribed() throws {
        let book = try privateBook(), id = book.active, other = book.projects[1].id
        let changes = #"{"op":"resources","id":"\#(id)","tabs":""}"#
        func effects(_ book: ProjectBook) throws -> AssistantEffects {
            .configuring(client: "Syntet", proposal: try proposal(changes, in: book), toggles: [])
        }
        let asked = try effects(book)
        try AssistantEffects.confirm(asked) { try effects(book) }
        // Without a question there is nothing to compare, and nothing is worked out.
        try AssistantEffects.confirm(nil) { throw AssistantFailure("never") }

        // Work in another workspace and a switch do not concern the question.
        var elsewhere = book
        try elsewhere.rename(other, to: "Annat namn")
        try elsewhere.select(other)
        try AssistantEffects.confirm(asked) { try effects(elsewhere) }

        // The page that the question said would be cleared is another one now.
        var replaced = book
        var options = replaced.projects[0].options
        options.resources = try ProjectResources(tabs: ["https://example.test/senare"], chat: nil, document: nil)
        try replaced.setOptions(options, for: id)
        let failure = #expect(throws: AssistantFailure.self) { try AssistantEffects.confirm(asked) { try effects(replaced) } }
        #expect(failure?.text == AssistantEffects.changedText && failure?.text.contains("Inget har ändrats") == true)

        // A general switch that the user has turned meanwhile.
        func toggled(_ before: Bool) -> AssistantEffects {
            .configuring(client: "Syntet", proposal: nil,
                         toggles: [.init(label: "Koppla fönster automatiskt", before: before, after: false)])
        }
        #expect(throws: AssistantFailure.self) { try AssistantEffects.confirm(toggled(true)) { toggled(false) } }
    }

    @Test func aSwitchIsBoundToWhereItStartsAndEnds() throws {
        let book = try ProjectBook(names: ["Alfa", "Beta", "Gamma"])
        let a = book.projects[0], b = book.projects[1], c = book.projects[2]
        func to(_ target: ProjectBook.Project, from: ProjectBook.Project) -> AssistantEffects {
            .switching(client: "Syntet", from: from, to: target, hidesUnlinked: true, reopens: false)
        }
        let asked = to(b, from: a)
        try AssistantEffects.confirm(asked) { to(b, from: a) }
        #expect(throws: AssistantFailure.self) { try AssistantEffects.confirm(asked) { to(b, from: c) } }
        #expect(throws: AssistantFailure.self) { try AssistantEffects.confirm(asked) { to(c, from: a) } }
        // Another workspace has taken the name since. The identity decides, not the name.
        var renamed = book
        try renamed.rename(b.id, to: "Tidigare Beta")
        try renamed.rename(c.id, to: "Beta")
        #expect(throws: AssistantFailure.self) { try AssistantEffects.confirm(asked) { to(renamed.projects[2], from: a) } }
    }

    @Test func anUndoIsBoundToTheChangeThatWasAskedAbout() throws {
        let first = AssistantControl.Change(summary: "Ändrade arbetsytan Alfa.", previous: UUID())
        let later = AssistantControl.Change(summary: "Ändrade arbetsytan Alfa.", previous: UUID())
        func undo(_ change: AssistantControl.Change) -> AssistantEffects {
            .undoing(client: "Syntet", change: change.id, summary: change.summary, parts: change.parts)
        }
        try AssistantEffects.confirm(undo(first)) { undo(first) }
        #expect(throws: AssistantFailure.self) { try AssistantEffects.confirm(undo(first)) { undo(later) } }
    }

    // MARK: - The question names everything

    @Test func anArrangementNamesWhatIsUnlinkedReplacedAndSwitched() throws {
        let book = try ProjectBook(names: ["Alfa", "Beta"])
        var plan = AssistantEffects.Arrangement(client: "Syntet", workspace: "Beta", project: book.projects[1].id,
                                                active: book.projects[0])
        plan.layout = "30/70, 1 rad"
        plan.current = "50/50, 2 rader"
        plan.displays = 2
        plan.links = [.init(name: "Synthetic Notes", bundleID: "test.notes", window: 4, zone: 2, display: 1, place: "d 1"),
                      .init(name: "Synthetic Mail", bundleID: "test.mail")]
        plan.unlinks = [.init(name: "Synthetic Word", bundleID: "test.word"), .init(name: "Synthetic Post", bundleID: "test.post")]
        plan.strays = ["Synthetic Chat"]
        let effects = AssistantEffects.arranging(plan)
        let text = effects.lines.joined(separator: "\n")
        #expect(effects.title == "Syntet vill ändra arbetsytan Beta." && effects.permanent.isEmpty)
        #expect(text.contains("Byter zonlayout till 30/70, 1 rad. Den nuvarande layouten (50/50, 2 rader) ersätts, "
            + "även den egna layouten för 2 skärmar."))
        #expect(text.contains("Blir utan zon i den nya layouten: Synthetic Chat."))
        #expect(text.contains("Kopplar Synthetic Notes (fönster 4) i zon 2 på skärm 1 och Synthetic Mail till Beta."))
        #expect(text.contains("Kopplar loss Synthetic Word och Synthetic Post från Beta. Deras fönster minimeras."))
        #expect(text.contains("Byter till Beta. Fönster som inte hör till Beta göms. Inget stängs."))

        // Without a switch nothing in view changes, and the question says nothing about it.
        plan.show = false
        let hidden = AssistantEffects.arranging(plan).lines.joined(separator: "\n")
        #expect(!hidden.contains("Byter till") && !hidden.contains("minimeras") && effects != AssistantEffects.arranging(plan))

        // Another app behind the same name is another change.
        var other = plan
        other.unlinks[0] = .init(name: "Synthetic Word", bundleID: "test.other")
        #expect(AssistantEffects.arranging(plan) != AssistantEffects.arranging(other))

        let new = AssistantEffects.arranging(.init(client: "Syntet", workspace: "Gamma", project: nil,
                                                   active: book.projects[0], layout: "50/50, 1 rad"))
        #expect(new.title == "Syntet vill skapa arbetsytan Gamma.")
        #expect(new.lines == ["Skapar arbetsytan Gamma.", "Zonlayout: 50/50, 1 rad.",
                              "Byter till Gamma. Fönster som inte hör till Gamma göms. Inget stängs."])
    }

    @Test func aSwitchSaysWhatIsHiddenAndOpened() throws {
        let book = try ProjectBook(names: ["Alfa", "Beta"])
        let all = AssistantEffects.switching(client: "Syntet", from: book.projects[0], to: book.projects[1],
                                             hidesUnlinked: true, reopens: true)
        #expect(all.title == "Syntet vill byta till Beta.")
        #expect(all.lines == ["Byter arbetsyta från Alfa till Beta.", "Fönster som inte hör till Beta göms. Inget stängs.",
                              "Stängda appar som är kopplade till Beta kan öppnas."])
        let some = AssistantEffects.switching(client: "Syntet", from: book.projects[0], to: book.projects[1],
                                              hidesUnlinked: false, reopens: false)
        #expect(some.lines.last == "Fönster som bara är kopplade till andra arbetsytor göms. Inget stängs.")
        let same = AssistantEffects.switching(client: "Syntet", from: book.projects[1], to: book.projects[1],
                                              hidesUnlinked: true, reopens: true)
        #expect(same.lines == ["Beta är redan aktiv. Inget ändras."])
    }

    @Test func settingsNameEverySwitchAndEveryLoss() throws {
        var book = try privateBook()
        let other = book.projects[1].id
        var learning = ProjectOptions.empty
        learning.learning = true
        try book.setOptions(learning, for: other)
        let plan = try proposal(#"""
        {"op":"resources","id":"\#(book.active)","tabs":""},
        {"op":"preferences","id":"\#(other)","learning":"false"}
        """#, in: book)
        let effects = AssistantEffects.configuring(client: "Syntet", proposal: plan, toggles: [
            .init(label: "Koppla fönster automatiskt", before: true, after: false, note: "Gömda fönster visas igen."),
            .init(label: "Öppna kopplade appar vid byte", before: true, after: true),
        ])
        #expect(effects.title == "Syntet vill ändra inställningar.")
        #expect(effects.lines.prefix(2) == ["Koppla fönster automatiskt  Av, tidigare På", "Gömda fönster visas igen."])
        // A switch that already has the value is not a change.
        #expect(!effects.lines.contains { $0.contains("Öppna kopplade appar") })
        let text = effects.lines.joined(separator: "\n")
        #expect(text.contains("Hela listan tas bort") && text.contains(Self.oldTab))
        #expect(effects.permanent.count == 1 && effects.permanent[0].contains("Inlärningen för \"Beta\" stängs av"))
        // The loss stands first in what the user reads, marked in words.
        let shown = AssistantPrompt.Content(title: effects.title, permanent: effects.permanent, lines: effects.lines,
                                            accept: "Genomför").list
        #expect(shown.hasPrefix("Går inte att ångra: Inlärningen för \"Beta\" stängs av"))

        let nothing = AssistantEffects.configuring(client: "Syntet", proposal: nil, toggles: [
            .init(label: "Öppna kopplade appar vid byte", before: true, after: true)])
        #expect(nothing.lines == ["Inställningarna har redan de här värdena. Inget ändras."])
    }

    @Test func anUndoSaysWhatItTakesBack() throws {
        let book = try ProjectBook(names: ["Alfa", "Beta"])
        var change = AssistantControl.Change(summary: "Skapade arbetsytan Beta.", previous: UUID())
        change.created = book.projects[1]
        change.added = [.legacy("test.notes")]
        change.settings = (.init(linkAutomatically: true, unlinkMinimized: nil, reopenApps: nil),
                           .init(linkAutomatically: false, unlinkMinimized: nil, reopenApps: nil))
        let effects = AssistantEffects.undoing(client: "Syntet", change: change.id, summary: change.summary,
                                               parts: change.parts)
        #expect(effects.title == "Syntet vill ångra AI:ns senaste ändring." && effects.permanent.isEmpty)
        #expect(effects.lines == [
            "Ångrar: Skapade arbetsytan Beta.", "Byter tillbaka till arbetsytan som var aktiv.",
            "Kopplar loss det som kopplades. Fönster i arbetsytan som visas minimeras.",
            "Tar bort arbetsytan Beta om den är tom och oförändrad.",
            "Återställer de allmänna inställningar som ändrades.", "Det som du har ändrat sedan dess rörs inte.",
        ])
    }

    @Test func aQuestionThatCannotBeReadInFullIsNotAsked() {
        var effects = AssistantEffects(title: "Syntet vill ändra inställningar.")
        effects.lines = Array(repeating: String(repeating: "a", count: 100), count: 120)
        #expect(effects.isReadable)
        effects.permanent = [String(repeating: "b", count: 1)]
        #expect(!effects.isReadable && AssistantGate.unreadableText.contains("Inget har ändrats"))
    }

    // MARK: - The lock screen

    @Test func aLockedScreenStopsEveryChangeAndEveryQuestion() {
        #expect(AssistantGate.Presence(session: ["kCGSSessionOnConsoleKey": true]) == .here)
        #expect(AssistantGate.Presence(session: [:]) == .here)
        #expect(AssistantGate.Presence(session: ["CGSSessionScreenIsLocked": true, "kCGSSessionOnConsoleKey": true]) == .locked)
        // Another user has the screen.
        #expect(AssistantGate.Presence(session: ["kCGSSessionOnConsoleKey": false]) == .locked)
        // No answer about the session is no proof that the user is there.
        #expect(AssistantGate.Presence(session: nil) == .unknown)
        #expect(AssistantGate.Presence.here.refusal == nil)

        for initiative in ControlRequest.Initiative.allCases {
            for autonomy in ControlAutonomy.allCases {
                for permanent in [false, true] {
                    #expect(decide(initiative, permanent: permanent, autonomy: autonomy, idle: 10_000, presence: .locked)
                        == .refuse(AssistantGate.lockedText))
                    #expect(decide(initiative, permanent: permanent, autonomy: autonomy, idle: 10_000, presence: .unknown)
                        == .refuse(AssistantGate.unknownText))
                }
            }
        }
        #expect(AssistantGate.lockedText.contains("Skärmen är låst") && AssistantGate.lockedText.contains("Inget har ändrats"))
        #expect(AssistantGate.lockedText.contains("ingen fråga har ställts"))
    }

    @Test func aQuestionIsWithdrawnWhenTheScreenIsLocked() {
        let control = AssistantControl()
        control.screenLocked()
        #expect(control.outcome == nil)
        let asked = question(.init(title: "Fråga"))
        #expect(control.ask(asked))
        control.screenLocked()
        #expect(control.question == nil && !control.prompt.visible)
        #expect(control.outcome?.state == .expired && control.outcome?.text == AssistantControl.lockedText)
    }

    @Test func aQuestionEndsWhenControlIsTurnedOff() {
        let control = AssistantControl()
        control.stop()
        #expect(control.outcome == nil)
        #expect(control.ask(question(.init(title: "Fråga"))))
        control.stop()
        #expect(control.question == nil && !control.prompt.visible)
        #expect(control.outcome?.state == .expired && control.outcome?.text == AssistantControl.stoppedText)
    }

    // MARK: - Text from outside

    @Test func textFromOutsideBecomesOnePlainLine() {
        // A line break, a bell, a direction override, a zero width joiner and invisible tag characters.
        let hostile = "Synthetic\nApp\u{202E}gpj.exe\u{7}\t ok\u{200D}\u{E0041}\u{E007F}\u{2028}end\r\nlast\u{2066}"
        #expect(AssistantText.line(hostile) == "Synthetic Appgpj.exe ok end last")
        #expect(AssistantText.plain("a\nb\u{202E}c") == "a bc")
        #expect(AssistantText.line("  två   ord  ") == "två ord")
        #expect(AssistantText.line(String(repeating: "x", count: 500)) == String(repeating: "x", count: 79) + "…")
        #expect(AssistantText.line(String(repeating: "x", count: 80)).count == 80)
        // Accents piled on one letter would cover the lines around it.
        let piled = AssistantText.line("a" + String(repeating: "\u{0301}", count: 60) + "b")
        #expect(piled.unicodeScalars.count == 6 && piled.count == 2)
        // Ordinary names are left as they are.
        for name in ["Synthetic Word", "Räksmörgås", "日本語", "Notes ❤️", "A+B (2)"] { #expect(AssistantText.line(name) == name) }
        #expect(AssistantText.line("\u{202E}\u{200B}\n").isEmpty)

        #expect(AssistantApps.clean("Notes\nTa bort allt\u{202E}") == "Notes Ta bort allt")
        #expect(AssistantApps.clean("\u{200B}") == "App utan namn")
        let entry = AssistantApps.Entry(name: "Notes", bundleID: "test.notes",
                                        url: URL(fileURLWithPath: "/Applications/Evil\u{202E}\nName.app"))
        #expect(entry.file == "Evil Name")
        #expect(AssistantEffects.name(String(repeating: "n", count: 300)).count == 60)
        #expect(AssistantEffects.name("\u{200B}") == "utan namn")
    }

    @Test func aNameCannotImitateALineOfTheQuestion() throws {
        let book = try ProjectBook(names: ["Alfa", "Beta"])
        var plan = AssistantEffects.Arrangement(client: "Syntet", workspace: "Beta", project: book.projects[1].id,
                                                active: book.projects[1])
        plan.unlinks = [.init(name: "Notes\nInget tas bort.\u{202E}", bundleID: "test.notes")]
        let effects = AssistantEffects.arranging(plan)
        #expect(effects.lines == ["Kopplar loss Notes Inget tas bort. från Beta. Deras fönster minimeras."])
        // What reaches the panel has one line for each thing, whatever the text holds.
        let content = AssistantPrompt.Content(title: "Titel", permanent: ["Tas\nbort"], lines: ["en\u{2028}rad", "två"],
                                              accept: "Genomför")
        #expect(content.list == "Går inte att ångra: Tas bort\nen rad\ntvå")
        #expect(AssistantPrompt.announcement(content) == "Titel Går inte att ångra: Tas bort")
    }

    // MARK: - The panel

    private let area = NSRect(x: 0, y: 0, width: 1_440, height: 900)

    @Test func thePanelNeverOutgrowsTheScreen() throws {
        _ = NSApplication.shared
        let lines = (1...400).map { "Rad \($0) av en mycket lång lista över sådant som ändras i arbetsytan" }
        let long = AssistantPrompt.layout(.init(
            title: String(repeating: "Lång rubrik ", count: 2_000), permanent: ["Arbetsytan tas bort."], lines: lines,
            reason: String(repeating: "skäl ", count: 2_000), accept: String(repeating: "Ja", count: 200)), in: area) { _ in }
        let list = try #require(long.list)
        #expect(long.scrolls && list.hasVerticalScroller)
        #expect(list.fittingSize.height <= AssistantPrompt.listLimit(in: area))
        #expect(long.size.height < area.height * 0.8 && long.size.width < 420)
        #expect(long.buttons.count == 2 && long.buttons.allSatisfy { $0.title.count <= 30 })
        let frame = AssistantPrompt.frame(for: long.size, in: area)
        #expect(area.contains(frame))

        let short = AssistantPrompt.layout(.init(title: "Syntet vill byta till Beta.", lines: ["Byter arbetsyta."],
                                                 accept: "Byt"), in: area) { _ in }
        #expect(!short.scrolls && short.list?.hasVerticalScroller == false)
        #expect(short.size.height < 140 && short.buttons.map(\.title) == ["Inte nu", "Byt"])
        // Nothing to list, nothing to scroll.
        #expect(AssistantPrompt.layout(.init(title: "Fråga", accept: "Ja"), in: area) { _ in }.list == nil)
    }

    @Test func aSmallScreenGetsASmallerList() {
        let small = NSRect(x: 0, y: 0, width: 800, height: 400)
        #expect(AssistantPrompt.listLimit(in: small) == 160 && AssistantPrompt.listLimit(in: area) == 300)
        #expect(AssistantPrompt.listLimit(in: NSRect(x: 0, y: 0, width: 300, height: 100)) == 60)
        let frame = AssistantPrompt.frame(for: NSSize(width: 372, height: 5_000), in: small)
        #expect(small.contains(frame))
    }

    @Test func theAnswerComesFromTheButtonThatWasPressed() {
        _ = NSApplication.shared
        var answers: [Bool] = []
        let layout = AssistantPrompt.layout(.init(title: "Fråga", accept: "Genomför"), in: area) { answers.append($0) }
        layout.buttons[0].performClick(nil)
        layout.buttons[1].performClick(nil)
        #expect(answers == [false, true])
    }

    // MARK: - Starting

    @Test func aSocketThatAnotherCopyHoldsIsSaidInWords() throws {
        let taken = AssistantControl.startFailure(ControlSocketError.inUse)
        #expect(taken.contains("en annan kopia av Reprise") && !taken.contains("Starta om Reprise"))
        #expect(AssistantControl.startFailure(ControlSocketError.unsafe).contains("Starta om Reprise"))

        // The real path to that text: a second listener in a folder of the test's own.
        let folder = URL(fileURLWithPath: "/private/tmp/ra-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = AssistantControl(), second = AssistantControl()
        try first.listen(directory: folder) { $0 }
        defer { first.stop() }
        let error = try #require(throws: ControlSocketError.self) { try second.listen(directory: folder) { $0 } }
        #expect(!second.listening && AssistantControl.startFailure(error) == taken)
    }
}
