import Foundation

/// Proves that one window follows the pointer during one press.
///
/// The window server moves a dragged window a little after the pointer. Compare the
/// window with recent pointer positions, never only with the newest one. Any two
/// samples of the same size can prove the motion, so a late start, a curve or one
/// size change does not block it. macOS also holds a window at the edge of another
/// window or the menu bar, and the distance to the pointer can stay changed afterwards.
/// A still window or a resize never matches.
struct DragMotion {
    private struct Point { let time: TimeInterval, value: CGPoint }
    private struct Sample { let time: TimeInterval, frame: CGRect }

    static let minTravel: CGFloat = 10
    static let tolerance: CGFloat = 4
    /// The longest time that a window may trail the pointer.
    static let maxLag: TimeInterval = 0.1
    private static let lagStep: TimeInterval = 1.0 / 120
    /// The delay varies by at most one display update, two steps, within one comparison.
    private static let lagVariation = 2
    /// Much longer than that variation, so it can never imitate movement or reverse its direction.
    static let minInterval: TimeInterval = 0.05
    private static let memory: TimeInterval = 0.3

    let anchor: CGPoint
    /// The press-time frame, kept for undo.
    let start: CGRect
    /// Stays true for the rest of the press.
    private(set) var proven = false
    private var path: [Point]
    private var samples: [Sample]

    /// Recent positions of this window in its current size.
    var frames: [CGRect] { samples.map(\.frame) }

    init(anchor: CGPoint, start: CGRect, time: TimeInterval) {
        self.anchor = anchor
        self.start = start
        path = [Point(time: time, value: anchor)]
        samples = [Sample(time: time, frame: start)]
    }

    /// Queued drag events can arrive after a newer live sample. Keep the path in time order.
    mutating func point(_ value: CGPoint, at time: TimeInterval) {
        guard time.isFinite, value.x.isFinite, value.y.isFinite, time > path[0].time else { return }
        let index = path.lastIndex { $0.time <= time }! + 1
        path.insert(Point(time: time, value: value), at: index)
        // Always keep one point before the window, so interpolation stays defined.
        while path.count > 2, path[1].time < time - Self.memory - Self.maxLag { path.removeFirst() }
    }

    /// Record the pointer before the frame.
    mutating func frame(_ frame: CGRect, at time: TimeInterval) {
        guard DragRelease.valid(frame), time.isFinite, let last = samples.last, time >= last.time else { return }
        // A new size starts a new comparison. A resize changes size all the time and never gets further.
        if !Self.sameSize(last.frame, frame) { samples.removeAll() }
        // An outer resize grip never drags the window.
        if !proven && start.contains(anchor) {
            proven = samples.contains {
                time - $0.time >= Self.minInterval && travelled($0.frame, frame) && follows($0, frame, at: time)
            }
        }
        samples.append(Sample(time: time, frame: frame))
        samples.removeAll { $0.time < time - Self.memory }
    }

    /// The released window has the size it was dragged with and still belongs to the pointer.
    func settled(_ frame: CGRect, at time: TimeInterval) -> Bool {
        guard proven, DragRelease.valid(frame), let last = samples.last, Self.sameSize(last.frame, frame) else { return false }
        return samples.contains { follows($0, frame, at: time) }
    }

    private func travelled(_ from: CGRect, _ to: CGRect) -> Bool {
        hypot(to.minX - from.minX, to.minY - from.minY) >= Self.minTravel
    }

    /// True if both frames sit at the same offset from the pointer path, each within the allowed delay.
    private func follows(_ sample: Sample, _ frame: CGRect, at time: TimeInterval) -> Bool {
        let dx = frame.minX - sample.frame.minX, dy = frame.minY - sample.frame.minY
        let from = trail(before: sample.time), to = trail(before: time)
        return from.indices.contains { first in
            to.indices.contains { second in
                guard abs(first - second) <= Self.lagVariation else { return false }
                let a = from[first], b = to[second]
                let px = b.x - a.x, py = b.y - a.y
                let x = abs(px - dx) <= Self.tolerance, y = abs(py - dy) <= Self.tolerance
                return x && y || x && abs(dx) >= Self.minTravel && Self.held(dy, pointer: py)
                    || y && abs(dy) >= Self.minTravel && Self.held(dx, pointer: px)
            }
        }
    }

    /// An edge stops one axis, wholly or partly, while the other keeps following.
    private static func held(_ moved: CGFloat, pointer: CGFloat) -> Bool {
        moved >= min(0, pointer) - 1 && moved <= max(0, pointer) + 1
    }

    private func trail(before time: TimeInterval) -> [CGPoint] {
        stride(from: 0, through: Self.maxLag, by: Self.lagStep).map { position(at: time - $0) }
    }

    private func position(at time: TimeInterval) -> CGPoint {
        guard let next = path.firstIndex(where: { $0.time > time }) else { return path[path.count - 1].value }
        guard next > 0 else { return path[0].value }
        let a = path[next - 1], b = path[next]
        let part = (time - a.time) / (b.time - a.time)
        return CGPoint(x: a.value.x + (b.value.x - a.value.x) * part, y: a.value.y + (b.value.y - a.value.y) * part)
    }

    private static func sameSize(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }
}
