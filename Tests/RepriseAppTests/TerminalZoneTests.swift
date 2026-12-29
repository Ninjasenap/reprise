import Foundation
@testable import RepriseMac
import Testing
@testable import RepriseApp

/// Sizes itself in whole cells and keeps its top left corner, as a terminal does.
@MainActor
private final class CellWindow: PlacementWindow {
    enum Reply { case cells, ignore, minimum(CGSize), userMoves(CGRect) }

    let closed = false
    var current: CGRect
    var cell = CGSize(width: 7, height: 15)
    var reply = Reply.cells
    private(set) var writes: [CGRect] = []

    init(_ frame: CGRect) { current = frame }

    func frame() throws -> CGRect { current }

    func snapped(_ frame: CGRect) -> CGRect {
        let width = (frame.width / cell.width).rounded(.down) * cell.width
        let height = ((frame.height - 32) / cell.height).rounded(.down) * cell.height + 32
        return CGRect(x: frame.minX, y: frame.maxY - height, width: width, height: height)
    }

    /// The real confirmation decides whether the result counts.
    func place(_ frame: CGRect, ifUnchanged expected: CGRect?) throws -> CGRect? {
        guard current == expected else { return nil }
        writes.append(frame)
        switch reply {
        case .cells: current = snapped(frame)
        case .ignore: break
        case .minimum(let size):
            let size = CGSize(width: max(size.width, frame.width), height: max(size.height, frame.height))
            current = CGRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height)
        case .userMoves(let moved): current = moved
        }
        return try FrameConfirmation.settle(target: frame, read: { self.current }, reposition: nil, pause: { _ in })
    }
}

@MainActor
struct TerminalZoneTests {
    private let start = CGRect(x: 30, y: 100, width: 700, height: 482)
    private let zone = CGRect(x: 0, y: 0, width: 1331, height: 1400)
    private let other = CGRect(x: 1331, y: 0, width: 1895, height: 1400)
    private let window: CellWindow
    private let history = PlacementHistory<CellWindow>()

    init() { window = CellWindow(start) }

    @discardableResult
    private func place(_ target: CGRect, from dragStart: CGRect? = nil) throws -> [CGRect] {
        try history.apply([(window, target)], dragStart: dragStart, allowed: { _ in true }, reachable: { _ in true },
                          canWrite: { true })
    }

    private func undo() throws {
        try history.undo(allowed: { _ in true }, reachable: { _ in true }, canWrite: { true })
    }

    @Test func aTerminalStaysInItsZoneAndCanBeTakenBack() throws {
        let reached = try place(zone)
        #expect(reached == [window.snapped(zone)])
        #expect(window.current.height == 1397 && window.current.width == 1330)
        #expect(window.current.maxY == zone.maxY)
        try undo()
        #expect(window.current == start)
        #expect(!history.canUndo)
    }

    @Test(arguments: [CGSize(width: 7, height: 15), CGSize(width: 14, height: 28), CGSize(width: 22, height: 43)])
    func rowsAndColumnsOfAnySizeUpToTheLimit(cell: CGSize) throws {
        window.cell = cell
        window.current = window.snapped(start)
        #expect(try place(zone) == [window.snapped(zone)])
    }

    /// Measured on a real terminal: 3 points too wide and 3 too low.
    @Test func aDifferenceOfThreePointsIsAccepted() throws {
        let target = CGRect(x: 0, y: 0, width: 1126, height: 493)
        window.reply = .userMoves(CGRect(x: 0, y: 3, width: 1129, height: 490))
        #expect(try place(target) == [CGRect(x: 0, y: 3, width: 1129, height: 490)])
    }

    @Test func undoOfADragReturnsToWhereTheDragBegan() throws {
        window.current = start.offsetBy(dx: 300, dy: 50)
        try place(zone, from: start)
        try undo()
        #expect(window.current == start)
    }

    @Test func aWindowThatDoesNotMoveIsRefused() {
        window.reply = .ignore
        #expect(throws: Desktop.Problem.unsupported) { try place(zone) }
        #expect(window.current == start)
        #expect(!history.canUndo)
    }

    @Test func aMinimumSizeIsNotMistakenForRows() {
        window.reply = .minimum(CGSize(width: 500, height: 332))
        let small = CGRect(x: 0, y: 0, width: 300, height: 700)
        #expect(throws: Desktop.Problem.incomplete) { try place(small) }
        #expect(window.current.width == 500)
    }

    @Test func aWindowThatTheUserMovesMeanwhileIsLeftAlone() {
        let moved = CGRect(x: 420, y: 90, width: 1330, height: 1397)
        window.reply = .userMoves(moved)
        #expect(throws: Desktop.Problem.incomplete) { try place(zone) }
        #expect(window.current == moved)
        #expect(window.writes == [zone])
    }

    @Test func aRefusedUndoIsNotReportedAsDone() throws {
        // Less than a step apart, so only the missing movement shows that nothing happened.
        let near = CGRect(x: 30, y: 85, width: 707, height: 497)
        window.current = near
        try history.apply([(window, start)], allowed: { _ in true }, reachable: { _ in true }, canWrite: { true })
        #expect(window.current == start)
        window.reply = .ignore
        #expect(throws: Desktop.Problem.incomplete) { try undo() }
        #expect(history.canUndo)
        window.reply = .cells
        try undo()
        #expect(window.current == near)
    }

    @Test func aFailureInAnotherWindowTakesTheTerminalBack() {
        let stubborn = CellWindow(CGRect(x: 900, y: 100, width: 700, height: 482))
        stubborn.reply = .ignore
        #expect(throws: Desktop.Problem.unsupported) {
            try history.apply([(window, zone), (stubborn, other)], allowed: { _ in true }, reachable: { _ in true },
                              canWrite: { true })
        }
        #expect(window.current == start)
    }

    /// The same steps as a switch: skip a window that is settled or that has reached what it can.
    private func visit(_ target: CGRect, _ reached: inout ReachedFrames<CellWindow>) throws {
        guard !ManagedWindow.matches(window.current, target),
              !reached.holds(window, target: target, frame: window.current) else { return }
        for frame in try place(target) { reached.note(window, target: target, frame: frame) }
    }

    @Test func repeatedSwitchesWriteOnlyWhenTheZoneChanges() throws {
        var reached = ReachedFrames<CellWindow>()
        for _ in 0..<4 { try visit(zone, &reached) }
        #expect(window.writes == [zone])
        // Another workspace has the same window in another zone.
        try visit(other, &reached)
        try visit(other, &reached)
        try visit(zone, &reached)
        try visit(zone, &reached)
        #expect(window.writes == [zone, other, zone])
        // A window that the user has moved goes back to its zone.
        window.current = window.current.offsetBy(dx: 40, dy: 0)
        try visit(zone, &reached)
        #expect(window.writes.count == 4)
    }

    @Test func reachedFramesAreBoundedAndForgotten() {
        var reached = ReachedFrames<CellWindow>()
        reached.note(window, target: zone, frame: zone)
        #expect(!reached.holds(window, target: zone, frame: zone))
        for step in 0...ReachedFrames<CellWindow>.limit {
            reached.note(window, target: zone.offsetBy(dx: CGFloat(step), dy: 0), frame: start)
        }
        #expect(!reached.holds(window, target: zone, frame: start))
        #expect(reached.holds(window, target: zone.offsetBy(dx: 1, dy: 0), frame: start))
        reached.prune { $0 === window }
        #expect(!reached.holds(window, target: zone.offsetBy(dx: 1, dy: 0), frame: start))
    }

    @Test func theNoticeSaysWhatDidNotFit() {
        let small = CGRect(x: 0, y: 0, width: 300, height: 700)
        let link = "Appen är kopplat till Kod."
        let tooWide = ZoneMisfit.explain(app: "Appen", link: link, frame: CGRect(x: 0, y: 0, width: 500, height: 700),
                                         zone: small, canUndo: false).text
        #expect(tooWide == link + " Fönstret får inte plats i zonen. Appen behöll 500 × 700 punkter och zonen är 300 × 700."
            + " Välj en större zon.")
        let back = ZoneMisfit.explain(app: "Appen", link: link, frame: start, zone: small, canUndo: true).text
        #expect(back.hasPrefix(link) && !back.contains("får inte plats") && back.hasSuffix("Ångra placering finns i menyn."))
    }

    /// Terminal ships with macOS, below a folder of its own.
    @Test func terminalCanHaveASavedLink() throws {
        let id = "com.apple.Terminal"
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        #expect(LinkPolicy.allows(id))
        #expect(LinkPolicy.isStandardLocation(url))
        #expect(LinkRefusal.check(pinned: false, reserved: false, bundleID: id, regular: true, standardLocation: true) == nil)
        let app = try ResumeSignature.identify(bundleID: id, at: url)
        #expect(app.team.isEmpty)
        #expect(try ResumeSignature.verify(app, at: url).name == "Terminal")
    }
}
