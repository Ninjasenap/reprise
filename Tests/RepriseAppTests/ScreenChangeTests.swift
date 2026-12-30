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

    private final class Window {}

    // MARK: Zones after a change of screens

    @Test func aWindowStaysWhereTheUserLeftItUntilSomethingElseMovesIt() {
        var moves = HandMoves<Window>()
        let window = Window(), other = Window()
        let left = CGRect(x: 100, y: 100, width: 800, height: 600)
        #expect(!moves.holds(window, frame: left))
        moves.note(window, frame: left)
        // Apps may round a frame by a point or two.
        #expect(moves.holds(window, frame: left) && moves.holds(window, frame: left.offsetBy(dx: 2, dy: -2)))
        #expect(!moves.holds(other, frame: left))
        // Reprise or macOS has moved it since, so it is no longer the user's placement.
        #expect(!moves.holds(window, frame: left.offsetBy(dx: 40, dy: 0)))
        let later = CGRect(x: 300, y: 200, width: 700, height: 500)
        moves.note(window, frame: later)
        #expect(moves.holds(window, frame: later) && !moves.holds(window, frame: left))
        moves.prune { $0 === window }
        #expect(!moves.holds(window, frame: later))
    }

    @Test func onlyTheLatestHandMovesAreKept() {
        var moves = HandMoves<Window>()
        let first = Window(), frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        moves.note(first, frame: frame)
        let later = (0..<HandMoves<Window>.limit).map { _ in Window() }
        for window in later { moves.note(window, frame: frame) }
        #expect(!moves.holds(first, frame: frame) && later.allSatisfy { moves.holds($0, frame: frame) })
    }

    /// Choosing the workspace that is already active places its windows again. Without windows it changes nothing.
    @Test func choosingTheActiveWorkspaceIsNoSwitch() throws {
        try delegate { app in
            let visit = app.desktop.visit, active = app.desktop.active.id
            let focused = try app.desktop.select(active, remembering: true)
            #expect(focused)
            #expect(app.desktop.visit == visit && app.desktop.active.id == active && !app.desktop.sharedPlacementFailed)
        }
    }

    // MARK: Space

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
