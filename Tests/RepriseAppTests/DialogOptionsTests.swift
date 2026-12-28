import AppKit
import Testing
@testable import RepriseApp

@MainActor
struct DialogOptionsTests {
    private let labels = [
        "Öppna sparade länkar i ett eget fönster",
        "Öppna kopplade filer och mappar",
        "Återställ anteckningar för arbetsytan",
        "Ordna kopplade fönster på den här skärmen",
    ]

    private func checkbox(_ title: String) -> NSButton {
        NSButton(checkboxWithTitle: title, target: nil, action: nil)
    }

    private func scrollPreview() -> NSScrollView {
        let preview = NSTextView.scrollableTextView()
        preview.frame = NSRect(x: 0, y: 0, width: 440, height: 236)
        preview.hasVerticalScroller = true
        return preview
    }

    private func expectTopDown(_ choices: [NSButton], in container: NSView) {
        #expect(container.window == nil)
        #expect(container.subviews.compactMap { $0 as? NSButton } == choices)
        for choice in choices {
            #expect(choice.superview === container)
            #expect(container.bounds.contains(choice.frame))
            #expect(choice.frame.width >= choice.intrinsicContentSize.width)
            #expect(choice.frame.height >= choice.intrinsicContentSize.height)
        }
        for (upper, lower) in zip(choices, choices.dropFirst()) {
            #expect(upper.frame.minY >= lower.frame.maxY)
        }
    }

    @Test func noChoicesKeepsPreviewUntouched() {
        let preview = scrollPreview()
        let frame = preview.frame
        #expect(AppDelegate.optionAccessory(preview: preview, options: []) === preview)
        #expect(preview.frame == frame)
        #expect(AppDelegate.optionAccessory(preview: nil, options: []) == nil)
    }

    @Test func singleStandaloneChoiceIsUsedDirectly() {
        let choice = checkbox(labels[3])
        #expect(AppDelegate.optionAccessory(preview: nil, options: [], option: choice) === choice)
        #expect(choice.frame.width >= choice.intrinsicContentSize.width)
    }

    @Test func singleChoiceKeepsPreviewSize() throws {
        let preview = scrollPreview()
        let choice = checkbox("Fäst fönstret")
        let container = try #require(AppDelegate.optionAccessory(preview: preview, options: [], option: choice))
        #expect(preview.frame.size == NSSize(width: 440, height: 236))
        #expect(choice.frame.origin == .zero)
        #expect(preview.frame.minY == choice.frame.height + 10)
        #expect(container.frame.size == NSSize(width: 440, height: 246 + choice.frame.height))
    }

    @Test func fourChoicesFitBelowReducedPreview() throws {
        let preview = scrollPreview()
        let text = try #require(preview.documentView as? NSTextView)
        text.string = "Öppna valda resurser"
        let choices = labels.map(checkbox)
        choices[1].state = .on
        let container = try #require(AppDelegate.optionAccessory(
            preview: preview, options: Array(choices.dropLast()), option: choices.last))
        expectTopDown(choices, in: container)
        #expect(preview.documentView === text)
        #expect(text.string == "Öppna valda resurser")
        #expect(preview.superview === container)
        #expect(container.bounds.contains(preview.frame))
        #expect(preview.frame.minY >= choices[0].frame.maxY)
        #expect(preview.frame.height >= 120)
        #expect(preview.frame.height < 236)
        #expect(container.frame.height <= 300)
        #expect(choices.map(\.state) == [.off, .on, .off, .off])
    }

    @Test func standaloneChoicesStackInOrder() throws {
        let choices = labels.map(checkbox)
        let container = try #require(AppDelegate.optionAccessory(preview: nil, options: choices))
        expectTopDown(choices, in: container)
        #expect(choices.last?.frame.origin == .zero)
        #expect(container.frame.height == choices[0].frame.maxY)
    }

    @Test func longLabelWidensScrollPreview() throws {
        let preview = scrollPreview()
        let long = checkbox("Öppna alla sparade länkar för arbetsytan i ett nytt och separat webbläsarfönster på den här skärmen")
        let choices = [long, checkbox(labels[3])]
        let container = try #require(AppDelegate.optionAccessory(preview: preview, options: choices))
        expectTopDown(choices, in: container)
        #expect(container.frame.width > 440)
        #expect(preview.frame.width == container.frame.width)
    }

    @Test func inputFieldKeepsItsSize() throws {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 25))
        let choices = labels.map(checkbox)
        let container = try #require(AppDelegate.optionAccessory(preview: field, options: choices))
        expectTopDown(choices, in: container)
        #expect(field.frame.size == NSSize(width: 290, height: 25))
        #expect(field.frame.minY >= choices[0].frame.maxY)
        #expect(container.bounds.contains(field.frame))
    }
}
