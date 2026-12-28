import CoreGraphics

public enum ZoneLayout: String, Codable, Sendable, CaseIterable {
    case focus, thirds, halves

    public static func focus(in frame: CGRect) -> [CGRect] {
        ZoneLayout.focus.frames(in: frame)
    }

    /// Left to right in display points. Round shared offsets once, before translation.
    public func frames(in frame: CGRect) -> [CGRect] {
        let cuts: [CGFloat]
        switch self {
        case .focus: cuts = [0.3, 0.7]
        case .thirds: cuts = [1 / 3, 2 / 3]
        case .halves: cuts = [0.5]
        }
        guard !frame.isInfinite, !frame.isEmpty, frame.size.width >= CGFloat(cuts.count + 1),
              frame.size.height > 0 else { return [] }
        let edges = [frame.minX] + cuts.map { frame.minX + ($0 * frame.width).rounded() } + [frame.maxX]
        return zip(edges, edges.dropFirst()).map { x, end in
            CGRect(x: x, y: frame.minY, width: end - x, height: frame.height)
        }
    }

    /// Half-open intervals assign every shared edge to the zone on its right.
    public func target(at point: CGPoint, in frame: CGRect) -> CGRect? {
        frames(in: frame).first { $0.contains(point) }
    }
}

/// One instance per verified window drag. The input adapter supplies exact
/// modifier matches and the usable frame of the display under the pointer.
public struct ZoneDrag: Sendable {
    public struct Placement: Sendable {
        public let destination: CGRect
        public let undoFrame: CGRect
    }

    private let originalFrame: CGRect
    private let layout: ZoneLayout
    private var shortcut: ZoneLayout?
    private var finished = false

    public init(originalFrame: CGRect, layout: ZoneLayout = .focus) {
        self.originalFrame = originalFrame
        self.layout = layout
    }

    public mutating func latch(_ layout: ZoneLayout) {
        if !finished { shortcut = layout }
    }

    public func preview(at point: CGPoint, in frame: CGRect, modifierOnly: Bool) -> CGRect? {
        guard !finished, shortcut != nil || modifierOnly else { return nil }
        return (shortcut ?? layout).target(at: point, in: frame)
    }

    public mutating func cancel() {
        finished = true
    }

    public mutating func drop(at point: CGPoint, in frame: CGRect, modifierOnly: Bool) -> Placement? {
        defer { finished = true }
        guard let target = preview(at: point, in: frame, modifierOnly: modifierOnly) else { return nil }
        return Placement(destination: target, undoFrame: originalFrame)
    }
}

/// Holds only authorised actions supplied by the coordinator. A sector index
/// is a selection, never an effect. Only confirmation returns an action.
public struct DialSelection<Action: Sendable>: Sendable {
    private let actions: [Action]
    private let openingPointer: CGPoint?
    private var finished = false
    public private(set) var candidate: Int?

    /// Pass the initial pointer location for hold-to-select, or nil for keyboard mode.
    public init(actions: [Action], openingPointer: CGPoint? = nil) {
        self.actions = actions
        self.openingPointer = openingPointer
    }

    /// The view supplies nil for the neutral hub and positions outside the ring.
    public mutating func point(at location: CGPoint, sector: Int?) {
        guard !finished, let openingPointer else { return }
        guard location != openingPointer, let sector, actions.indices.contains(sector) else {
            candidate = nil
            return
        }
        candidate = sector
    }

    /// A discrete target from a menu, a keyboard or a pointer after hit testing.
    public mutating func highlight(_ index: Int?) {
        guard !finished else { return }
        candidate = index.flatMap { actions.indices.contains($0) ? $0 : nil }
    }

    public mutating func step(backwards: Bool = false) {
        guard !finished, openingPointer == nil, !actions.isEmpty else { return }
        let count = actions.count
        let current = candidate ?? (backwards ? 0 : count - 1)
        candidate = (current + (backwards ? count - 1 : 1)) % count
    }

    public mutating func cancel() {
        candidate = nil
        finished = true
    }

    public mutating func confirm() -> Action? {
        defer { cancel() }
        guard let candidate else { return nil }
        return actions[candidate]
    }
}
