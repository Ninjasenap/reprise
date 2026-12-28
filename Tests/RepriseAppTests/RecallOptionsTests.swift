import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct RecallOptionsTests {
    private let one = "https://example.test/one"
    private let two = "https://example.test/two"
    private let chat = "https://chatgpt.com/c/00000000-0000-0000-0000-000000000001"
    private let document = URL(fileURLWithPath: "/synthetic/Sample.docx", isDirectory: false)
    private let edgeTitle = "Visa flikarna i Edge"

    init() { _ = NSApplication.shared }

    private func full() throws -> ProjectResources {
        try ProjectResources(tabs: [two, one, two], chat: chat, document: document)
    }

    @Test func buttonsAreOrderedAndCheckedByDefault() throws {
        let options = RecallOptions(resources: try full(), edgeTitle: edgeTitle)
        #expect(options.buttons.map(\.title) == ["Visa dokumentet i Word", edgeTitle])
        #expect(options.buttons.allSatisfy { $0.isEnabled && $0.state == .on && $0.window == nil })
    }

    @Test(arguments: [NSControl.StateValue.on, .off, .mixed], [NSControl.StateValue.on, .off, .mixed])
    func everyCombinationReturnsOnlyCheckedGroups(word: NSControl.StateValue, edge: NSControl.StateValue) throws {
        let options = RecallOptions(resources: try full(), edgeTitle: edgeTitle)
        try #require(options.buttons.count == 2)
        options.buttons.forEach { $0.allowsMixedState = true }
        options.buttons[0].state = word
        options.buttons[1].state = edge
        #expect(options.buttons.map(\.state) == [word, edge])
        let result = try options.selected(skip: false)
        #expect(result.document == (word == .on ? document : nil))
        #expect(result.tabs == (edge == .on ? [two, one, two] : []))
        #expect(result.chat == (edge == .on ? chat : nil))
        #expect(result.hasContent == (word == .on || edge == .on))
        // Skip wins over any checkbox state.
        let skipped = try options.selected(skip: true)
        #expect(skipped == .empty)
    }

    @Test func noContentHasNoButtons() throws {
        let options = RecallOptions(resources: .empty, edgeTitle: edgeTitle)
        #expect(options.buttons.isEmpty)
        let result = try options.selected(skip: false)
        #expect(result == .empty)
    }

    @Test func missingGroupsAreNeitherShownNorInvented() throws {
        let cases: [(ProjectResources, String)] = [
            (try ProjectResources(tabs: [], chat: chat, document: nil), edgeTitle),
            (try ProjectResources(tabs: [one], chat: nil, document: nil), edgeTitle),
            (try ProjectResources(tabs: [], chat: nil, document: document), "Visa dokumentet i Word"),
        ]
        for (resources, title) in cases {
            let options = RecallOptions(resources: resources, edgeTitle: edgeTitle)
            #expect(options.buttons.map(\.title) == [title])
            let checked = try options.selected(skip: false)
            #expect(checked == resources)
            options.buttons.first?.state = .off
            let unchecked = try options.selected(skip: false)
            #expect(unchecked == .empty)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func unavailableEdgeCannotBeSelected(includeWord: Bool, includeTabs: Bool) throws {
        let file = includeWord ? document : nil
        let resources = try ProjectResources(tabs: includeTabs ? [two, one] : [], chat: chat, document: file)
        let options = RecallOptions(resources: resources, edgeTitle: edgeTitle, edgeAvailable: false)
        let edge = try #require(options.buttons.last)
        #expect(edge.title == edgeTitle)
        #expect(!edge.isEnabled && edge.state == .off)
        let expected = try ProjectResources(tabs: [], chat: nil, document: file)
        #expect(try options.selected(skip: false) == expected)
        edge.state = .on
        #expect(edge.state == .on)
        #expect(try options.selected(skip: false) == expected)
        edge.isEnabled = true
        #expect(try options.selected(skip: false) == expected)
    }

    @Test func selectionNeitherMutatesNorLeaksBetweenRuns() throws {
        let original = try full()
        let first = RecallOptions(resources: original, edgeTitle: edgeTitle)
        first.buttons.forEach { $0.state = .off }
        let none = try first.selected(skip: false)
        #expect(none == .empty)
        let unchanged = try full()
        #expect(original == unchanged)

        let second = RecallOptions(resources: original, edgeTitle: edgeTitle)
        #expect(second.buttons.allSatisfy { $0.state == .on })
        let all = try second.selected(skip: false)
        #expect(all == original)

        // Rechecking restores the full selection, and skip leaves states alone.
        first.buttons.forEach { $0.state = .on }
        _ = try first.selected(skip: true)
        let restored = try first.selected(skip: false)
        #expect(restored == original)
    }
}
