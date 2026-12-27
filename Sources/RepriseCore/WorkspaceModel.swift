import CoreGraphics
import Foundation

/// A synthetic model. Callers verify app identity and window lifetimes before binding.
public struct WorkspaceModel {
    public typealias WorkspaceID = UUID

    public struct WindowID: Hashable, Sendable {
        public let app: String
        public let processLifetime: UUID
        public let number: Int

        public init(app: String, processLifetime: UUID, number: Int) {
            self.app = app
            self.processLifetime = processLifetime
            self.number = number
        }
    }

    public struct Launch: Hashable, Sendable {
        public let app: String
        public let workspace: WorkspaceID
        fileprivate let token = UUID()
    }

    public enum Open: Equatable {
        case focus(WindowID)
        case request(Launch)
        case pending(Launch)
    }

    public enum Resolution: Equatable {
        case attached, needsChoice, expired
    }

    public private(set) var names: [WorkspaceID: String]
    public private(set) var active: WorkspaceID
    public private(set) var owners: [WindowID: WorkspaceID] = [:]
    public private(set) var pins: [WindowID: Set<WorkspaceID>] = [:]
    private var recent: [WorkspaceID: [WindowID]] = [:]
    private var pending: [Launch] = []
    private var wantsFocus: Launch?

    public init(named name: String) {
        let id = WorkspaceID()
        active = id
        names = [id: name]
    }

    public mutating func create(_ name: String) -> WorkspaceID {
        let id = WorkspaceID()
        names[id] = name
        return id
    }

    public mutating func rename(_ id: WorkspaceID, to name: String) {
        guard names[id] != nil else { return }
        names[id] = name
    }

    public var visible: Set<WindowID> {
        Set(owners.keys.filter { owners[$0] == active || pins[$0]?.contains(active) == true })
    }

    public var focus: WindowID? {
        recent[active]?.first
    }

    public mutating func switchTo(_ id: WorkspaceID) {
        guard names[id] != nil, id != active else { return }
        active = id
        wantsFocus = nil
    }

    public mutating func select(_ window: WindowID) {
        guard visible.contains(window) else { return }
        wantsFocus = nil
        recent[active, default: []].removeAll { $0 == window }
        recent[active, default: []].insert(window, at: 0)
    }

    public mutating func attach(_ window: WindowID) {
        guard owners[window] == nil else { return }
        owners[window] = active
        select(window)
    }

    public mutating func move(_ window: WindowID, to destination: WorkspaceID) {
        guard owners[window] == active, names[destination] != nil, destination != active else { return }
        detach(window)
        owners[window] = destination
        recent[destination, default: []].append(window)
    }

    /// The empty scope removes an existing pin.
    public mutating func pin(_ window: WindowID, alsoIn scope: Set<WorkspaceID>) {
        guard let owner = owners[window], scope.isSubset(of: names.keys) else { return }
        let extras = scope.subtracting([owner])
        pins[window] = extras.isEmpty ? nil : extras
        for id in names.keys where id != owner && !extras.contains(id) {
            recent[id]?.removeAll { $0 == window }
        }
    }

    public mutating func detach(_ window: WindowID) {
        owners[window] = nil
        pins[window] = nil
        for id in names.keys { recent[id]?.removeAll { $0 == window } }
    }

    public mutating func retire(_ id: WorkspaceID) {
        guard names.count > 1, names.removeValue(forKey: id) != nil else { return }
        if active == id, let next = names.keys.min(by: { $0.uuidString < $1.uuidString }) {
            switchTo(next)
        }
        pending.removeAll { $0.workspace == id }
        recent[id] = nil
        for (window, owner) in owners where id == owner { detach(window) }
        for (window, scope) in pins where scope.contains(id) {
            pin(window, alsoIn: scope.subtracting([id]))
        }
    }

    public struct Close: Hashable {
        public let window: WindowID
        fileprivate let token = UUID()
    }

    private var closing: Set<Close> = []

    /// Check scope before delivering a close request. A later switch cannot change the recipient.
    public mutating func requestClose(_ window: WindowID) -> Close? {
        guard owners[window] == active, pins[window] == nil,
              !closing.contains(where: { $0.window == window }) else { return nil }
        let request = Close(window: window)
        closing.insert(request)
        return request
    }

    /// The app reports whether the window actually closed, including save prompt cancellation.
    public mutating func finishClose(_ request: Close, closed: Bool) {
        guard closing.remove(request) != nil, closed else { return }
        detach(request.window)
    }

    public mutating func open(_ app: String, newWindow: Bool = false) -> Open {
        if !newWindow {
            if let window = recent[active]?.first(where: { $0.app == app && owners[$0] == active }) {
                select(window)
                return .focus(window)
            }
            if let request = pending.last(where: { $0.app == app && $0.workspace == active }) {
                wantsFocus = request
                return .pending(request)
            }
        }
        let request = Launch(app: app, workspace: active)
        pending.append(request)
        wantsFocus = request
        return .request(request)
    }

    /// Use windows correlated to this launch. Supply an empty set for unknown origins.
    public mutating func resolve(_ request: Launch, candidates: Set<WindowID>) -> Resolution {
        guard let index = pending.firstIndex(of: request) else { return .expired }
        pending.remove(at: index)
        let shouldFocus = wantsFocus == request && active == request.workspace
        if wantsFocus == request { wantsFocus = nil }
        guard candidates.count == 1, let window = candidates.first,
              window.app == request.app, owners[window] == nil else { return .needsChoice }
        owners[window] = request.workspace
        recent[request.workspace, default: []].append(window)
        if shouldFocus { select(window) }
        return .attached
    }

    /// A simulated restart retains only identities reverified by the caller.
    public mutating func restart(verified: Set<WindowID>) -> Set<WindowID> {
        pending.removeAll()
        closing.removeAll()
        wantsFocus = nil
        let missing = Set(owners.keys).subtracting(verified)
        for window in missing { detach(window) }
        return missing
    }
}

extension WorkspaceModel {
    public struct Move {
        public let window: WindowID
        public let frame: CGRect

        public init(_ window: WindowID, to frame: CGRect) {
            self.window = window
            self.frame = frame
        }
    }

    public struct MoveReport {
        public let failed: WindowID?
        public let restored: Set<WindowID>
        public let remaining: Set<WindowID>
        public let unreachable: Set<WindowID>
    }

    /// One display and unique window IDs. Read back even a failed write before recovering.
    public func place(
        _ moves: [Move], within screen: CGRect,
        read: (WindowID) -> CGRect?, write: (WindowID, CGRect) -> Bool
    ) -> MoveReport {
        let targets = Set(moves.map(\.window))
        var previous: [Move] = []
        var failed: WindowID?
        var restored: Set<WindowID> = []
        for move in moves {
            guard owners[move.window] == active, targets.count == moves.count,
                  !move.frame.isEmpty, screen.contains(move.frame),
                  let original = read(move.window), screen.contains(original) else {
                failed = move.window
                break
            }
            previous.append(Move(move.window, to: original))
            let accepted = write(move.window, move.frame)
            let actual = read(move.window)
            guard accepted, actual == move.frame else {
                failed = move.window
                break
            }
        }
        var remaining: Set<WindowID> = []
        if failed != nil {
            for prior in previous.reversed() where read(prior.window) != prior.frame {
                _ = write(prior.window, prior.frame)
                if read(prior.window) == prior.frame {
                    restored.insert(prior.window)
                } else {
                    remaining.insert(prior.window)
                }
            }
        }
        let unreachable = targets.filter { id in
            guard let frame = read(id) else { return true }
            return !screen.intersects(frame) || frame.isEmpty
        }
        return MoveReport(failed: failed, restored: restored, remaining: remaining, unreachable: unreachable)
    }
}
