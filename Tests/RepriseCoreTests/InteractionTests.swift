import CoreGraphics
import Testing
import RepriseCore

struct InteractionTests {
    private let wide = CGRect(x: 0, y: 31, width: 5120, height: 1409)
    private let left = CGRect(x: -1728, y: -120, width: 1728, height: 1100)
    private let original = CGRect(x: 500, y: 120, width: 800, height: 480)

    @Test func focusUsesTheAvailableScreen() {
        let zones = ZoneLayout.focus(in: wide)
        #expect(zones.map(\.width) == [1536, 2048, 1536])
        #expect(zones.map(\.minX) == [0, 1536, 3584])
        #expect(zones.allSatisfy { $0.minY == wide.minY && $0.height == wide.height })
        #expect(ZoneLayout.focus(in: .zero).isEmpty)
        #expect(ZoneLayout.focus(in: CGRect(x: 0, y: 0, width: 1, height: 7)).isEmpty)
    }

    @Test func thirdsAndFocusPreserveOuterEdges() throws {
        for frame in [wide, left, CGRect(x: 1440, y: 0, width: 1000, height: 803),
                      CGRect(x: -5, y: -2, width: 5, height: 10),
                      CGRect(x: 47.5, y: 10, width: 1201.5, height: 980)] {
            for layout in [ZoneLayout.thirds, .focus] {
                let zones = layout.frames(in: frame)
                try #require(zones.count == 3)
                #expect(zones.first?.minX == frame.minX)
                #expect(zones.last?.maxX == frame.maxX)
                for (a, b) in zip(zones, zones.dropFirst()) {
                    #expect(a.maxX == b.minX)
                    #expect(layout.target(at: CGPoint(x: b.minX, y: b.midY), in: frame) == b)
                }
                #expect(layout.target(at: CGPoint(x: frame.maxX, y: frame.midY), in: frame) == nil)
            }
        }
        let tiny = CGRect(x: -5, y: -2, width: 5, height: 10)
        #expect(ZoneLayout.focus(in: tiny).map(\.width) == [2, 2, 1])
        let scaled = CGRect(x: 1440, y: 0, width: 1000, height: 803)
        #expect(ZoneLayout.thirds.frames(in: scaled).map(\.width) == [333, 334, 333])
    }

    @Test func modifierDropCommitsOnce() throws {
        var drag = ZoneDrag(originalFrame: original)
        let point = CGPoint(x: -1210, y: 0)
        #expect(drag.preview(at: point, in: left, modifierOnly: false) == nil)
        let target = try #require(drag.preview(at: point, in: left, modifierOnly: true))
        #expect(target.minX == -1210)
        #expect(target.maxX == -518)
        let result = drag.drop(at: point, in: left, modifierOnly: true)
        let drop = try #require(result)
        #expect(drop.destination == target)
        #expect(drop.undoFrame == original)
        #expect(drag.drop(at: point, in: left, modifierOnly: true) == nil)
    }

    @Test func releaseEscapeAndOutsidePreventPlacement() {
        let point = CGPoint(x: 5, y: 75)
        var released = ZoneDrag(originalFrame: original)
        #expect(released.preview(at: point, in: wide, modifierOnly: true) != nil)
        #expect(released.drop(at: point, in: wide, modifierOnly: false) == nil)
        for latch in [false, true] {
            var drag = ZoneDrag(originalFrame: original)
            if latch { drag.latch(.focus) }
            drag.cancel()
            drag.latch(.focus)
            #expect(drag.preview(at: point, in: wide, modifierOnly: true) == nil)
            #expect(drag.drop(at: point, in: wide, modifierOnly: true) == nil)
        }
        var outside = ZoneDrag(originalFrame: original)
        outside.latch(.focus)
        #expect(outside.drop(at: .zero, in: wide, modifierOnly: true) == nil)
        #expect(outside.drop(at: point, in: wide, modifierOnly: true) == nil)
    }

    @Test func shortcutSurvivesKeyReleaseAndFollowsPointerToNewScreen() throws {
        let start = CGPoint(x: -1400, y: 0)
        var drag = ZoneDrag(originalFrame: original, layout: .thirds)
        #expect(drag.preview(at: start, in: left, modifierOnly: true)?.width == 576)
        drag.latch(.focus)
        #expect(drag.preview(at: start, in: left, modifierOnly: false)?.width == 518)
        let point = CGPoint(x: 3584, y: 100)
        let result = drag.drop(at: point, in: wide, modifierOnly: false)
        let drop = try #require(result)
        #expect(drop.destination == ZoneLayout.focus(in: wide).last)
        #expect(drop.undoFrame == original)
        #expect(drag.drop(at: point, in: wide, modifierOnly: false) == nil)
    }

    @Test func shortcutLayoutIsScopedToOneDrag() {
        var drag = ZoneDrag(originalFrame: original)
        let start = CGPoint(x: 5, y: 90)
        let end = CGPoint(x: 5000, y: 90)
        #expect(drag.preview(at: start, in: wide, modifierOnly: true)?.width == 1536)
        drag.latch(.halves)
        let placement = drag.drop(at: end, in: wide, modifierOnly: false)
        #expect(placement?.destination == CGRect(x: 2560, y: 31, width: 2560, height: 1409))
        var next = ZoneDrag(originalFrame: original)
        #expect(next.drop(at: end, in: wide, modifierOnly: false) == nil)
    }
}

struct DialSelectionTests {
    private enum Command: Equatable, Sendable {
        case switchTo(Int)
        case moveTo(Int)
        case applyLayout
    }

    @Test func pointerSelectionRequiresDeliberateMovement() {
        let start = CGPoint(x: 1, y: 1)
        let end = CGPoint(x: 40, y: 80)
        let actions: [Command] = [.switchTo(1), .switchTo(2)]
        var dial = DialSelection(actions: actions, openingPointer: start)
        dial.point(at: start, sector: 1)
        #expect(dial.confirm() == nil)
        dial = DialSelection(actions: actions, openingPointer: start)
        dial.point(at: end, sector: 1)
        dial.point(at: CGPoint(x: 50, y: 50), sector: nil)
        #expect(dial.confirm() == nil)
        dial = DialSelection(actions: actions, openingPointer: start)
        dial.point(at: end, sector: 1)
        #expect(dial.candidate == 1)
        #expect(dial.confirm() == .switchTo(2))
        #expect(dial.confirm() == nil)
    }

    @Test func keyboardCanConfirmThroughOverflow() {
        var dial = DialSelection(actions: (1...12).map(Command.switchTo))
        for _ in 1...12 { dial.step() }
        #expect(dial.candidate == 11)
        dial.step()
        #expect(dial.candidate == 0)
        dial.step(backwards: true)
        #expect(dial.confirm() == .switchTo(12))
        #expect(dial.confirm() == nil)
    }

    @Test func oneCommandOrNoneForEveryDialAction() {
        for command in [Command.switchTo(2), .moveTo(2), .applyLayout] {
            var dial = DialSelection(actions: [command])
            dial.step()
            dial.cancel()
            dial.step()
            #expect(dial.confirm() == nil)
            dial = DialSelection(actions: [command])
            dial.step()
            #expect(dial.confirm() == command)
            #expect(dial.confirm() == nil)
        }
    }
}
