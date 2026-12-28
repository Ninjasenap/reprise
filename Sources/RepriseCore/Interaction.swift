import CoreGraphics

public enum ZoneLayout: String, Codable, Sendable, CaseIterable {
    case focus, thirds, halves

    public static func focus(in frame: CGRect) -> [CGRect] {
        ZoneLayout.focus.frames(in: frame)
    }

    public func frames(in frame: CGRect) -> [CGRect] {
        ZoneTemplate.preset(self).frames(in: frame)
    }

    public func target(at point: CGPoint, in frame: CGRect) -> CGRect? {
        ZoneTemplate.preset(self).target(at: point, in: frame)
    }
}

/// One instance per verified window drag. The input adapter supplies exact
/// modifier matches and the usable frame of the display under the pointer.
public struct ZoneDrag: Sendable {
    public struct Placement: Sendable {
        public let destination: CGRect
        public let undoFrame: CGRect
        /// The layout that was shown, which may be a quick layout.
        public let template: ZoneTemplate
    }

    private let originalFrame: CGRect
    private let template: ZoneTemplate
    private var shortcut: ZoneTemplate?
    private var finished = false

    public init(originalFrame: CGRect, layout: ZoneLayout = .focus) {
        self.init(originalFrame: originalFrame, template: .preset(layout))
    }

    public init(originalFrame: CGRect, template: ZoneTemplate) {
        self.originalFrame = originalFrame
        self.template = template
    }

    public mutating func latch(_ layout: ZoneLayout) {
        latch(.preset(layout))
    }

    public mutating func latch(_ template: ZoneTemplate) {
        if !finished { shortcut = template }
    }

    public func preview(at point: CGPoint, in frame: CGRect, modifierOnly: Bool) -> CGRect? {
        guard !finished, shortcut != nil || modifierOnly else { return nil }
        return (shortcut ?? template).target(at: point, in: frame)
    }

    public mutating func cancel() {
        finished = true
    }

    public mutating func drop(at point: CGPoint, in frame: CGRect, modifierOnly: Bool) -> Placement? {
        defer { finished = true }
        guard let target = preview(at: point, in: frame, modifierOnly: modifierOnly) else { return nil }
        return Placement(destination: target, undoFrame: originalFrame, template: shortcut ?? template)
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
