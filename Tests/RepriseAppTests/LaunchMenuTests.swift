#if DEBUG
import AppKit
import Testing
@testable import RepriseApp

@MainActor
struct LaunchMenuTests {
    @Test(arguments: [[UInt32](), [9], [9, 8], [2, 9, 8, 13], HotKeys.bindings.map(\.id)])
    func launchersAndTooltipAgreeWithoutInstallingShortcuts(_ failures: [UInt32]) throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try AppDelegate(testing: Desktop(directory: root))
        let guide = ShortcutGuide(failures: failures)
        let menu = NSMenu()
        app.addLaunchers(to: menu, shortcuts: guide)
        try #require(menu.items.count >= 2)
        #expect(menu.items[0].title == "Visa Krans" + guide.dialSuffix)
        #expect(menu.items[0].image?.isTemplate == true)
        #expect(menu.items[1].title == "Sök arbetsyta…" + guide.searchSuffix)
        #expect(menu.items.contains { $0.title == "Granska projekt i Krans…" && $0.isEnabled })
        let retry = menu.items.filter { $0.title.hasPrefix("Försök aktivera") }
        #expect(retry.count == (failures.isEmpty ? 0 : 1))
        for label in guide.unavailable { #expect(retry.first?.toolTip?.contains(label) == true) }

        let description = AppDelegate.statusDescription(project: "Studio", guide: guide)
        #expect(description.hasPrefix("Reprise · Studio"))
        #expect(description.contains("⌃⌘K") == !failures.contains(9))
        #expect(description.contains("Hyper + F") == (failures.contains(8) && !failures.contains(13)))
        #expect(description.contains("Ej aktiva") == !failures.isEmpty)
    }
}
#endif
