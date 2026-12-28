import AppKit
import Testing
@testable import RepriseApp

@MainActor
struct NewDocumentPanelTests {
    @Test func rememberingAlwaysRequiresAnotherOptIn() {
        _ = NSApplication.shared
        let first = NewDocumentPanel.option()
        #expect(first.state == .off)
        #expect(!first.allowsMixedState && first.isEnabled)
        #expect(first.title == "Kom ihåg dokumentet i arbetsytan")
        #expect(first.toolTip?.contains("lokalt") == true)
        first.state = .on
        let next = NewDocumentPanel.option()
        #expect(next !== first && next.state == .off)
    }

    @Test func replacingShowsBothPathsAndHasNoImplicitAccept() throws {
        _ = NSApplication.shared
        let original = URL(fileURLWithPath: "/Fixture/A/Report.docx", isDirectory: false)
        let proposed = URL(fileURLWithPath: "/Fixture/B/Report.docx", isDirectory: false)
        let alert = try #require(NewDocumentPanel.replacement(
            projectName: "Studio\u{202E}", original: original, proposed: proposed))
        alert.layout()
        #expect(!alert.window.isVisible)
        #expect(!alert.messageText.contains("\u{202E}"))
        let scroll = try #require(alert.accessoryView as? NSScrollView)
        let view = try #require(scroll.documentView as? NSTextView)
        #expect(!view.isEditable)
        #expect(view.string.contains(original.path) && view.string.contains(proposed.path))
        try #require(alert.buttons.count == 2)
        let cancel = alert.buttons[0], replace = alert.buttons[1]
        #expect(cancel.title == "Avbryt" && cancel.keyEquivalent == "\u{1b}")
        #expect(alert.window.initialFirstResponder === cancel)
        #expect(replace.hasDestructiveAction && replace.keyEquivalent.isEmpty)
        #expect(alert.window.defaultButtonCell == nil)
    }
}
