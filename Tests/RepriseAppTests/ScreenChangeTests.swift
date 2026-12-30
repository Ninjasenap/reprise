#if DEBUG
import AppKit
import Foundation
import Testing
@testable import RepriseApp

/// What a change of screens and a change of Space each end. Nothing here touches a real window or display.
@MainActor
struct ScreenChangeTests {
    private func delegate(_ body: (AppDelegate) throws -> Void) throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(AppDelegate(testing: Desktop(directory: root), directory: root))
    }

    /// Both end what was started for the view that the user has left. Only new screens start a linking pass over.
    @Test func aChangeOfSpaceIsNoChangeOfScreens() throws {
        try delegate { app in
            let screens = app.screenGeneration, view = app.displayGeneration
            app.spaceChanged(Notification(name: NSWorkspace.activeSpaceDidChangeNotification))
            #expect(app.screenGeneration == screens && app.displayGeneration == view &+ 1)
            app.displaysChanged(Notification(name: NSApplication.didChangeScreenParametersNotification))
            #expect(app.screenGeneration == screens &+ 1 && app.displayGeneration == view &+ 2)
        }
    }
}
#endif
