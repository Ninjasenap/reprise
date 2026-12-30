import Foundation
import RepriseCore
import Testing
@testable import RepriseApp

struct RankCase: Sendable {
    let name: String
    let query: String
    let expected: Int?
}

@Suite struct ProjectPaletteRankTests {
    @Test(arguments: [
        RankCase(name: "atlas", query: "", expected: 0),
        RankCase(name: "atlas", query: "atlas", expected: 0),
        RankCase(name: "atlas nord", query: "atl", expected: 1),
        RankCase(name: "atlas nord", query: "nord", expected: 2),
        RankCase(name: "atlas", query: "projekt atlas halvor", expected: 3),
        RankCase(name: "årsplan", query: "projekt årsplan", expected: 3),
        RankCase(name: "atlas", query: "projekt atlasen", expected: nil),
        RankCase(name: "atlas", query: "boreal", expected: nil)
    ])
    func ranksMatch(_ example: RankCase) {
        #expect(ProjectPalette.rank(name: example.name, query: example.query) == example.expected)
    }

    /// The text for no match says that a part of the name is enough, and that a longer request needs all of it.
    /// It used to say that the whole name is needed.
    @Test func theAdviceForNoMatchIsTrue() {
        #expect(ProjectPalette.noMatch
            == "Ingen träff. Skriv en del av arbetsytans namn, eller hela namnet i en längre begäran.")
        let name = "kvartalsrapport"
        for part in ["k", "kvartal", "tals", "rapport"] {
            #expect(ProjectPalette.rank(name: name, query: part) != nil, "\(part)")
        }
        #expect(ProjectPalette.rank(name: name, query: "visa kvartal nu") == nil)
        #expect(ProjectPalette.rank(name: name, query: "visa kvartalsrapport nu") == 3)
    }
}

@MainActor
@Suite struct ResourcesDraftTests {
    private let chat = "https://chatgpt.com/c/00000000-0000-4000-8000-000000000001"
    private let document = URL(fileURLWithPath: "/synthetic/brief.docx", isDirectory: false)

    @Test func preservesInitialResources() throws {
        let initial = try ProjectResources(
            tabs: ["https://example.com/b", "https://example.com/a"], chat: chat, document: document)
        #expect(ResourcesEditor.Draft(initial: initial).resources == initial)
        #expect(ResourcesEditor.Draft(initial: .empty).resources == .empty)
    }

    @Test func trimsRowsAndKeepsOrder() {
        let draft = ResourcesEditor.Draft(initial: .empty)
        draft.tabsText = "  https://example.com/b \r\n\n\thttps://example.com/a\n"
        #expect(draft.tabsError == nil)
        #expect(draft.resources?.tabs == ["https://example.com/b", "https://example.com/a"])
    }

    @Test(arguments: ["http://example.com/a", "https://example.com/a?q=1", "https://example.com/a#part",
                      "https://user:synthetic@example.com/a", "https://example.com/login"])
    func reportsVisibleRowOfInvalidTab(_ address: String) {
        let draft = ResourcesEditor.Draft(initial: .empty)
        draft.tabsText = "https://example.com/ok\n\n" + address
        #expect(draft.tabsError?.hasPrefix("Rad 3 ") == true)
        #expect(draft.resources == nil)
    }

    @Test func limitsTabCount() {
        let draft = ResourcesEditor.Draft(initial: .empty)
        let tabs = (1...9).map { "https://example.com/\($0)" }
        draft.tabsText = tabs.prefix(8).joined(separator: "\n")
        #expect(draft.tabsError == nil)
        #expect(draft.resources?.tabs.count == 8)
        draft.tabsText = tabs.joined(separator: "\n")
        #expect(draft.tabsError?.hasPrefix("Högst 8 ") == true)
        #expect(draft.resources == nil)
    }

    @Test func validatesOptionalChat() {
        let draft = ResourcesEditor.Draft(initial: .empty)
        draft.chatText = " \n"
        #expect(draft.chatError == nil)
        #expect(draft.resources == .empty)
        draft.chatText = "  \(chat)\n"
        #expect(draft.chatError == nil)
        #expect(draft.resources?.chat == chat)
        draft.chatText = "https://chatgpt.com/c/invalid"
        #expect(draft.chatError != nil)
        #expect(draft.resources == nil)
    }

    @Test func rejectedDocumentKeepsPreviousLink() {
        let draft = ResourcesEditor.Draft(initial: .empty)
        draft.link(document)
        draft.link(URL(fileURLWithPath: "/synthetic/brief.pdf", isDirectory: false))
        #expect(draft.documentError != nil)
        #expect(draft.resources?.document == document)
        draft.unlink()
        #expect(draft.documentError == nil)
        #expect(draft.resources == .empty)
    }
}
