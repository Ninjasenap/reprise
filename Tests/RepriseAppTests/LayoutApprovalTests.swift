import AppKit
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
struct LayoutApprovalTests {
    @Test(arguments: [false, true])
    func alertHasNoImplicitSaveAndDisclosesOverrides(replacing: Bool) throws {
        _ = NSApplication.shared
        let book = try ProjectBook(names: ["Studio", "Other"])
        let template = try ZoneTemplate(name: "Plan", widths: [26, 37, 37], rows: 1)
        let old = try ZoneTemplate(name: "Plan", widths: [40, 60], rows: 2)
        let override = try ZoneTemplate(name: "Display", widths: [65, 35], rows: 1)
        let alert = AppDelegate.layoutAlert(template, project: book.projects[0], replaced: replacing ? old : nil,
                                            override: replacing ? override : nil,
                                            area: CGSize(width: 5120, height: 1415))
        #expect(!alert.window.isVisible)
        #expect(alert.window.defaultButtonCell == nil)
        #expect(alert.buttons[0].keyEquivalent.isEmpty)
        #expect(alert.buttons[0].hasDestructiveAction == replacing)
        #expect(alert.buttons[1].keyEquivalent == "\u{1b}")
        #expect(alert.accessoryView is LayoutDiagram)
        #expect(alert.informativeText.contains("Studio"))
        #expect(!alert.informativeText.contains("Other"))
        #expect(alert.informativeText.contains("26/37/37"))
        #expect(alert.informativeText.contains("40/60") == replacing)
        #expect(alert.informativeText.contains("65/35") == replacing)
        #expect(alert.informativeText.contains("Följ arbetsytans standard") == replacing)
        #expect(alert.informativeText.contains("Inga fönster flyttas"))
    }
}
