import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
@Suite struct RecallAccessoryTests {
    private let longText = (1...200).map { "Syntetisk rad \($0) med text som ska kunna läsas" }
        .joined(separator: "\n")

    private func template() throws -> ZoneTemplate {
        try ZoneTemplate(name: "Syntetisk", widths: [26, 37, 37], rows: 1)
    }

    private func choice(_ title: String) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        button.setAccessibilityLabel("Val \(title)")
        return button
    }

    /// Expects detached views in top down order without clipping or overlap.
    private func expectStack(_ views: [NSView], in container: NSView) {
        #expect(container.window == nil)
        #expect(container.subviews == views)
        #expect(container.frame.height <= 320)
        for view in views {
            #expect(view.superview === container)
            #expect(container.bounds.contains(view.frame))
            #expect(view.frame.width > 0 && view.frame.height > 0)
        }
        for (upper, lower) in zip(views, views.dropFirst()) {
            #expect(upper.frame.minY >= lower.frame.maxY)
        }
        for button in views.compactMap({ $0 as? NSButton }) {
            #expect(button.frame.width >= button.intrinsicContentSize.width)
            #expect(button.frame.height >= button.intrinsicContentSize.height)
        }
    }

    @Test func compactDiagramDocumentAndChoicesFit() throws {
        let diagram = LayoutDiagram(template: try template(), width: 5120, height: 1440, compact: true)
        #expect(diagram.frame.size == NSSize(width: 440, height: 92))
        let diagramLabel = try #require(diagram.accessibilityLabel())
        #expect(diagramLabel.contains("5120 punkter"))
        let scroll = try #require(AppDelegate.documentPreview(longText, title: "Granska återställning"))
        let choices = ["Visa dokumentet i Word", "Kontrollera Edge innan du öppnar fler länkar",
                       "Ordna kopplade fönster på den här skärmen"].map(choice)
        choices[0].state = .on
        choices[1].isEnabled = false

        let container = try #require(AppDelegate.optionAccessory(
            preview: scroll, options: Array(choices.dropLast()), option: choices.last, diagram: diagram))
        container.layoutSubtreeIfNeeded()
        expectStack([diagram, scroll] + choices, in: container)
        #expect(scroll.frame.height >= 120)
        #expect(scroll.hasVerticalScroller)
        #expect(diagram.frame.size == NSSize(width: 440, height: 92))

        let text = try #require(scroll.documentView as? NSTextView)
        #expect(text.string == longText)
        #expect(!text.isEditable)
        #expect(text.isSelectable)
        #expect(text.accessibilityLabel() == "Granska återställning")
        #expect(diagram.accessibilityLabel() == diagramLabel)
        #expect(choices.map(\.isEnabled) == [true, false, true])
        #expect(choices.map(\.state) == [.on, .off, .off])
        #expect(choices.map { $0.accessibilityLabel() } == choices.map { "Val \($0.title)" })

        let frames = container.subviews.map(\.frame)
        text.scrollRangeToVisible(NSRange(location: text.string.utf16.count, length: 0))
        #expect(scroll.contentView.bounds.minY > 0)
        #expect(container.subviews.map(\.frame) == frames)
    }

    @Test func fullDiagramWithArrangeOnlyFits() throws {
        let diagram = LayoutDiagram(template: try template(), width: 5120, height: 1440)
        let arrange = choice("Ordna kopplade fönster på den här skärmen")
        arrange.state = .on
        let container = try #require(AppDelegate.optionAccessory(
            preview: nil, options: [], option: arrange, diagram: diagram))
        expectStack([diagram, arrange], in: container)
        #expect(diagram.frame.size == NSSize(width: 440, height: 145))
        #expect(arrange.state == .on)
    }

    @Test func callersWithoutDiagramKeepTheirLayout() throws {
        let scroll = try #require(AppDelegate.documentPreview(longText, title: "Dokument"))
        #expect(AppDelegate.optionAccessory(preview: scroll, options: []) === scroll)
        #expect(scroll.frame.size == NSSize(width: 440, height: 236))

        let arrange = choice("Ordna fönster")
        #expect(AppDelegate.optionAccessory(preview: nil, options: [], option: arrange) === arrange)
        let container = try #require(AppDelegate.optionAccessory(preview: scroll, options: [arrange]))
        expectStack([scroll, arrange], in: container)
        #expect(scroll.frame.size == NSSize(width: 440, height: 236))
        #expect(container.frame.height == 246 + arrange.frame.height)
    }

    @Test func editablePreviewStaysOptIn() throws {
        let scroll = try #require(AppDelegate.documentPreview("Utkast", title: "Redigera", editable: true))
        let text = try #require(scroll.documentView as? NSTextView)
        #expect(text.isEditable)
        #expect(text.isSelectable)
        #expect(text.accessibilityLabel() == "Redigera")
    }
}
