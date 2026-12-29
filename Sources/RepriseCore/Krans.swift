import Foundation

/// A single showing of the dial. Coordinates are local to the ring with y down.
public struct Krans: Sendable {
    /// What a release, click or Return means.
    public struct Choice: Equatable, Sendable {
        public let id: UUID
        /// Index of the app in the workspace's fan, or nil for the workspace itself.
        public let window: Int?

        public init(id: UUID, window: Int? = nil) {
            self.id = id
            self.window = window
        }
    }

    /// How long a pointer on its way to the fan may cross another sector, since its latest movement and in all.
    static let patience = (still: Duration.milliseconds(80), total: Duration.milliseconds(400))
    private static let jitter: CGFloat = 5

    private let ids: [UUID]
    private let active: Int
    private let diameter: CGFloat
    private let windows: [Int]
    /// False when the fan only informs.
    public let choosesWindows: Bool
    private var anchor: CGPoint
    private var pointerLocked = true
    private var lastPointer: CGPoint
    private var crossing: (began: Duration, latest: Duration)?
    public private(set) var page = 0
    public private(set) var finished = false
    /// The highlighted workspace.
    public private(set) var candidate: Int?
    /// The highlighted app in the candidate's fan.
    public private(set) var window: Int?
    /// The workspace whose fan is shown. It stays open when the pointer leaves the fan sideways.
    public private(set) var open: Int?

    public static func pageSize(for count: Int) -> Int { count > 8 ? 6 : max(1, count) }
    public var pageSize: Int { Self.pageSize(for: ids.count) }
    public var indices: Range<Int> {
        (page * pageSize)..<min(ids.count, (page + 1) * pageSize)
    }
    public var hasOverflow: Bool { ids.count > pageSize }

    /// `windows` holds the number of apps to show for each workspace.
    public init(ids: [UUID], active: UUID, diameter: CGFloat, opening: CGPoint, windows: [Int] = [],
                choosesWindows: Bool = true) {
        self.ids = ids
        self.active = ids.firstIndex(of: active) ?? 0
        self.diameter = diameter
        self.windows = windows
        self.choosesWindows = choosesWindows
        self.anchor = opening
        self.lastPointer = opening
        page = self.active / pageSize
    }

    /// Empty for a workspace without apps and for one on another page.
    public func fan(of index: Int) -> DialFan {
        let shown = indices.contains(index) && windows.indices.contains(index)
        return DialFan(count: shown ? windows[index] : 0, diameter: diameter,
                       sector: index - indices.lowerBound, sectors: indices.count)
    }

    private mutating func select(_ index: Int?, window: Int? = nil) {
        candidate = index
        self.window = choosesWindows ? window : nil
        crossing = nil
    }

    private mutating func selectSector(_ index: Int?) {
        select(index)
        open = index
    }

    public func hit(_ p: CGPoint) -> Int? {
        let geometry = RingGeometry(count: indices.count, diameter: diameter)
        return geometry.sector(at: p).map { indices.lowerBound + $0 }
    }

    public mutating func point(_ p: CGPoint, at time: Duration) {
        guard !finished, p != lastPointer else { return }
        let previous = lastPointer
        lastPointer = p
        if pointerLocked {
            guard hypot(p.x - anchor.x, p.y - anchor.y) > Self.jitter else { return }
            pointerLocked = false
        }
        if hypot(p.x - diameter / 2, p.y - diameter / 2) > RingGeometry.outerRadius(diameter) {
            // Outside the ring only the open fan can be chosen, also where it covers another sector's direction.
            guard let open else { return select(nil) }
            switch fan(of: open).hit(p) {
            case .icon(let icon): select(open, window: icon)
            case .edge: select(open)
            case nil: select(nil)
            }
            return
        }
        let sector = hit(p)
        if let open, let sector, sector != open, fan(of: open).isAhead(of: p, from: previous) {
            let began = crossing?.began ?? time
            if time - began < Self.patience.total {
                crossing = (began, time)
                return
            }
        }
        selectSector(sector)
    }

    /// Call regularly. A pointer that stops in another sector has chosen that one. True if anything changed.
    public mutating func settle(at time: Duration) -> Bool {
        guard !finished, let crossing, time - crossing.latest >= Self.patience.still else { return false }
        selectSector(hit(lastPointer))
        return true
    }

    private mutating func lockPointer() {
        pointerLocked = true
        anchor = lastPointer
    }

    /// The next workspace, across pages.
    public mutating func step(backwards: Bool) {
        guard !finished, !ids.isEmpty else { return }
        let base = candidate ?? (backwards ? indices.upperBound : indices.lowerBound - 1)
        let next = (base + (backwards ? -1 : 1) + ids.count) % ids.count
        lockPointer()
        page = next / pageSize
        selectSector(next)
    }

    /// Goes out into the fan of the highlighted workspace, or of the active one.
    public mutating func enterFan() {
        guard !finished, choosesWindows, window == nil, !ids.isEmpty else { return }
        let index = candidate ?? active
        lockPointer()
        page = index / pageSize
        selectSector(index)
        window = fan(of: index).nearest
    }

    /// The next app in the fan, or false if none is highlighted.
    public mutating func stepWindow(backwards: Bool) -> Bool {
        guard !finished, let candidate, let window else { return false }
        let count = windows[candidate]
        lockPointer()
        self.window = (window + (backwards ? count - 1 : 1)) % count
        return true
    }

    /// Back to the workspace itself.
    public mutating func leaveFan() {
        guard !finished, window != nil else { return }
        lockPointer()
        window = nil
    }

    public mutating func nextPage() {
        guard !finished, hasOverflow else { return }
        lockPointer()
        page = 1 - page
        selectSector(nil)
    }

    public mutating func cancel() {
        finished = true
        selectSector(nil)
    }

    public mutating func confirm() -> Choice? {
        guard !finished else { return nil }
        let choice = candidate.map { Choice(id: ids[$0], window: window) }
        cancel()
        return choice
    }

    /// `window` is an app in the open fan.
    public mutating func click(_ index: Int, window: Int? = nil) -> Choice? {
        guard !finished, indices.contains(index) else { return nil }
        if let window {
            guard choosesWindows, windows.indices.contains(index), (0..<windows[index]).contains(window) else { return nil }
        }
        select(index, window: window)
        return confirm()
    }
}
