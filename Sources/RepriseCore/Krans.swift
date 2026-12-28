import Foundation

/// A single showing of the dial. Coordinates are local to the dial with y down.
public struct Krans: Sendable {
    private var dial: DialSelection<UUID>
    private let ids: [UUID]
    private let diameter: CGFloat
    private var anchor: CGPoint
    private var pointerLocked = true
    private var lastPointer: CGPoint
    private var since: Duration?
    public private(set) var page = 0
    public private(set) var finished = false
    public var candidate: Int? { dial.candidate }
    public var pageSize: Int { ids.count > 8 ? 6 : max(1, ids.count) }
    public var indices: Range<Int> {
        (page * pageSize)..<min(ids.count, (page + 1) * pageSize)
    }
    public var hasOverflow: Bool { ids.count > pageSize }
    public static let delay: Duration = .milliseconds(420)

    private let previewDelay: Duration

    public init(ids: [UUID], active: UUID, diameter: CGFloat, opening: CGPoint, delay: Duration = Self.delay) {
        previewDelay = min(.milliseconds(1500), max(.milliseconds(150), delay))
        self.ids = ids
        self.diameter = diameter
        self.dial = DialSelection(actions: ids)
        self.anchor = opening
        self.lastPointer = opening
        page = (ids.firstIndex(of: active) ?? 0) / pageSize
    }

    private mutating func set(_ index: Int?, at time: Duration) {
        guard !finished, index != candidate else { return }
        dial.highlight(index)
        since = candidate == nil ? nil : time
    }

    public func hit(_ p: CGPoint) -> Int? {
        let geometry = RingGeometry(count: indices.count, diameter: diameter)
        return geometry.sector(at: p).map { indices.lowerBound + $0 }
    }

    public mutating func point(_ p: CGPoint, at time: Duration) {
        guard !finished, p != lastPointer else { return }
        lastPointer = p
        if pointerLocked {
            guard hypot(p.x - anchor.x, p.y - anchor.y) > 5 else { return }
            pointerLocked = false
        }
        let new = hit(p)
        if new != candidate || hypot(p.x - anchor.x, p.y - anchor.y) > 5 {
            anchor = p
            since = new == nil ? nil : time
        }
        set(new, at: time)
    }

    public mutating func step(backwards: Bool, at time: Duration) {
        guard !finished, !ids.isEmpty else { return }
        let base = candidate ?? (backwards ? indices.upperBound : indices.lowerBound - 1)
        let next = (base + (backwards ? -1 : 1) + ids.count) % ids.count
        pointerLocked = true
        anchor = lastPointer
        page = next / pageSize
        set(next, at: time)
    }

    public mutating func nextPage() {
        guard !finished, hasOverflow else { return }
        pointerLocked = true
        anchor = lastPointer
        page = 1 - page
        dial.highlight(nil)
        since = nil
    }

    public func preview(at time: Duration) -> Int? {
        guard !finished, let since, time - since >= previewDelay else { return nil }
        return candidate
    }

    public mutating func cancel() {
        finished = true
        dial.cancel()
    }

    public mutating func confirm() -> UUID? {
        finished = true
        return dial.confirm()
    }

    public mutating func click(_ index: Int) -> UUID? {
        guard !finished, indices.contains(index) else { return nil }
        dial.highlight(index)
        return confirm()
    }
}
