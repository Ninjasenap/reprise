import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

struct RecallChoiceTests {
    @Test func labelsDistinguishLiteralNameFromArrangementAndOmitResources() throws {
        var book = try ProjectBook(names: ["Studio", "Studio halvor"])
        var options = ProjectOptions.empty
        options.resources = try ProjectResources(tabs: ["https://example.test/hidden"], chat: nil, document: nil)
        try book.setOptions(options, for: book.active)
        let plans = LocalRecall.candidates("Studio halvor", in: book)
        let choices = RecallChoice.choices(plans + plans, in: book)
        #expect(choices.map(\.plan) == plans)
        #expect(choices.map(\.title) == ["”Studio” · Vald layout · Halvor · 50/50",
                                       "”Studio halvor” · Utan vald layout"])
        let unrelated = try ProjectBook(names: ["Studio", "Studio halvor"])
        #expect(RecallChoice.choices(plans, in: unrelated).isEmpty)
    }

    @Test func fourWayAmbiguityHasFourDifferentLabelsAndPreservesOrder() throws {
        let book = try ProjectBook(names: ["Atlas", "projekt Atlas", "Atlas halvor", "projekt Atlas halvor"])
        let plans = LocalRecall.candidates("projekt Atlas halvor", in: book)
        let choices = RecallChoice.choices(plans, in: book)
        #expect(Set(choices.map(\.title)).count == 4)
        #expect(choices.map(\.plan.target) == book.projects.map(\.id))
    }

    @Test @MainActor func popupCannotPreviewAPlaceholder() {
        _ = NSApplication.shared
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.autoenablesItems = false
        let button = NSButton()
        let gate = RecallApproval(button: button)
        #expect(!button.isEnabled && button.keyEquivalent.isEmpty)
        let placeholder = NSMenuItem(title: "Placeholder", action: nil, keyEquivalent: "")
        placeholder.tag = -1
        placeholder.isEnabled = false
        let item = NSMenuItem(title: "Choice", action: nil, keyEquivalent: "")
        item.tag = 0
        popup.menu?.addItem(placeholder)
        popup.menu?.addItem(item)
        popup.select(placeholder)
        gate.selectionChanged(popup)
        #expect(!button.isEnabled)
        popup.select(item)
        gate.selectionChanged(popup)
        #expect(button.isEnabled && button.keyEquivalent == "\r")
        popup.select(placeholder)
        gate.selectionChanged(popup)
        #expect(!button.isEnabled && button.keyEquivalent.isEmpty)
        #expect(button.window == nil && popup.window == nil)
    }
}
