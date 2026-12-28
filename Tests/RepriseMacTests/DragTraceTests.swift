import Foundation
import Testing
@testable import RepriseMac

/// One synthetic press, sampled at 60 Hz. The window follows the pointer a fixed time behind it.
struct DragTrace: Sendable, CustomTestStringConvertible {
    var name: String
    var path: @Sendable (Double) -> CGVector
    var duration = 1.0
    /// How far the window server trails the pointer.
    var lag = 0.025
    var modifierAt = 0.05
    /// When the first geometry read of the pressed window finished.
    var firstRead = 0.0
    /// macOS restores the free size once, shortly after a tiled window starts to move.
    var untiledAt: Double?
    /// Movement limit for the top edge, like the menu bar.
    var ceiling: CGFloat?

    static let start = CGRect(x: 1500, y: 600, width: 520, height: 332)
    static let anchor = CGPoint(x: 1760, y: 922)
    static let step = 1.0 / 60

    var testDescription: String { name }

    func pointer(_ time: Double) -> CGPoint {
        let move = path(min(max(time, 0), duration))
        return CGPoint(x: Self.anchor.x + move.dx, y: Self.anchor.y + move.dy)
    }

    func frame(_ time: Double) -> CGRect {
        let point = pointer(time - lag)
        var frame = Self.start.offsetBy(dx: point.x - Self.anchor.x, dy: point.y - Self.anchor.y)
        if let untiledAt, time < untiledAt {
            // Still tiled: a larger frame whose top left corner follows the pointer.
            frame = CGRect(x: frame.minX - 200, y: frame.minY - 500, width: 1200, height: 832)
        }
        if let ceiling, frame.maxY > ceiling { frame.origin.y = ceiling - frame.height }
        return frame
    }

    static let arc: @Sendable (Double) -> CGVector = { time in
        CGVector(dx: 400 * sin(time * 4), dy: -240 * (1 - cos(time * 4)))
    }

    static let all: [DragTrace] = [
        .init(name: "straight", path: { CGVector(dx: 600 * $0, dy: -100 * $0) }),
        .init(name: "slow, late modifier", path: { CGVector(dx: 200 * $0, dy: -30 * $0) }, duration: 1.5, modifierAt: 0.5),
        .init(name: "very late modifier", path: { CGVector(dx: 170 * $0, dy: -20 * $0) }, duration: 3, modifierAt: 2),
        .init(name: "fast", path: { CGVector(dx: 3600 * $0, dy: -320 * $0) }, duration: 0.25),
        .init(name: "curve", path: arc, duration: 1.2),
        .init(name: "curve, late modifier", path: arc, duration: 1.2, modifierAt: 0.5),
        .init(name: "first read after 60 ms", path: { CGVector(dx: 600 * $0, dy: -100 * $0) }, firstRead: 0.06),
        .init(name: "tiled window restores its size", path: { CGVector(dx: 500 * $0, dy: -200 * $0) },
              modifierAt: 0.3, untiledAt: 0.1),
        .init(name: "held at the menu bar", path: { CGVector(dx: 400 * $0, dy: 60 * $0) }, ceiling: 934)
    ]
}

struct DragTraceTests {
    /// Whether zones would be visible at each 60 Hz tick while the button is down.
    private func visibility(_ trace: DragTrace) -> [(time: Double, shown: Bool)] {
        // Without a readable frame at the press, the comparison starts at the first one.
        var motion = DragMotion(anchor: DragTrace.anchor, start: trace.frame(trace.firstRead), time: 0)
        return stride(from: DragTrace.step, to: trace.duration, by: DragTrace.step).map { time in
            motion.point(trace.pointer(time), at: time)
            if time >= trace.firstRead { motion.frame(trace.frame(time), at: time) }
            return (time, motion.proven && time >= trace.modifierAt)
        }
    }

    @Test(arguments: DragTrace.all) func zonesAppearWithin100MillisecondsAndStay(_ trace: DragTrace) throws {
        let ticks = visibility(trace)
        let first = try #require(ticks.first { $0.shown }, "Zones never appeared")
        #expect(first.time <= max(trace.modifierAt, trace.firstRead) + 0.1 + DragTrace.step)
        #expect(ticks.allSatisfy { $0.time < first.time || $0.shown }, "Zones flickered")
    }

    private func replay(_ rows: [[Double]], grip: CGPoint) -> (motion: DragMotion, provenAt: Double?) {
        let start = CGRect(x: 1500, y: 600, width: DragRecording.size.width, height: DragRecording.size.height)
        let anchor = CGPoint(x: start.minX + grip.x, y: start.maxY - grip.y)
        var motion = DragMotion(anchor: anchor, start: start, time: 0)
        var provenAt: Double?
        for row in rows {
            let time = row[0] / 1000
            motion.point(CGPoint(x: anchor.x + row[1], y: anchor.y - row[2]), at: time)
            let frame = CGRect(x: start.minX + row[3], y: start.minY - row[4] - row[6],
                               width: start.width + row[5], height: start.height + row[6])
            motion.frame(frame, at: time)
            if motion.proven && provenAt == nil { provenAt = time }
        }
        return (motion, provenAt)
    }

    /// Another window held this one back, and it stayed 33 pt behind the pointer for the rest of the drag.
    @Test func aRecordedDragPastAnotherWindowIsProvenLongBeforeALateModifier() throws {
        let result = replay(DragRecording.slowPastAnotherWindow, grip: CGPoint(x: 260, y: 10))
        #expect(try #require(result.provenAt) < 0.2)
        let last = try #require(DragRecording.slowPastAnotherWindow.last)
        #expect(last[1] - last[3] > 30)
        let resting = try #require(result.motion.frames.last)
        #expect(result.motion.settled(resting, at: last[0] / 1000 + 0.02))
    }

    @Test func theSameDragIsProvenEvenIfObservationStartsAfterTheOffsetChanged() throws {
        let rows = DragRecording.slowPastAnotherWindow.filter { $0[0] > 700 }
        let start = CGRect(x: 1500, y: 600, width: 520, height: 332)
        let anchor = CGPoint(x: 1760, y: 922)
        var motion = DragMotion(anchor: anchor, start: start, time: 0)
        var provenAt: Double?
        for row in rows {
            motion.point(CGPoint(x: anchor.x + row[1], y: anchor.y - row[2]), at: row[0] / 1000)
            motion.frame(start.offsetBy(dx: row[3], dy: -row[4]), at: row[0] / 1000)
            if motion.proven && provenAt == nil { provenAt = row[0] / 1000 }
        }
        #expect(try #require(provenAt) < 0.85)
    }

    @Test func aRecordedCurveIsProvenBeforeALateModifier() throws {
        let result = replay(DragRecording.curveLateModifier, grip: CGPoint(x: 260, y: 10))
        #expect(try #require(result.provenAt) < 0.15)
    }

    @Test func recordedTextSelectionAndEdgeResizeNeverActivate() {
        #expect(replay(DragRecording.textSelection, grip: CGPoint(x: 60, y: 120)).provenAt == nil)
        #expect(replay(DragRecording.edgeResize, grip: CGPoint(x: 519, y: 200)).provenAt == nil)
    }
}
