import Foundation

/// Tracks canonical handles by reference identity. The caller owns handle
/// validation. The read and write closures use true for a minimized window.
@MainActor
public final class WindowGroup<Handle: AnyObject> {
    public enum Failure: Error { case busy, unconfirmedWrite, invalidMove, invalidPin, invalidExclusion, invalidShare }

    private enum Minimization { case unowned, owned, uncertain }

    private final class Entry {
        let handle: Handle
        var workspace: UUID
        var pinned = false
        var state = Minimization.unowned
        /// Additional workspaces only. The owner is never listed here.
        var shares: Set<UUID> = []
        /// Zone choices for the owner and the additional workspaces.
        var zones: [UUID: SharedZone] = [:]
        /// Focus recency for each workspace where the window is a member. Higher is more recent.
        var recency: [UUID: Int]

        init(_ handle: Handle, in workspace: UUID, recency: Int) {
            self.handle = handle
            self.workspace = workspace
            self.recency = [workspace: recency]
        }

        func isMember(of id: UUID) -> Bool { workspace == id || shares.contains(id) }
    }

    /// One attempted change. The window had the opposite state before it.
    private final class Change {
        let entry: Entry
        let hide: Bool
        /// True until a hide has completed without throwing.
        var mayHideLater: Bool
        /// Present only while a started action awaits completion.
        var finish: (@MainActor () throws -> Void)?

        init(_ entry: Entry, hide: Bool) {
            self.entry = entry
            self.hide = hide
            self.mayHideLater = hide
        }
    }

    // Changes of ownership also write entries through touch. A transition
    // can change the active workspace without moving a single entry.
    private var focusRevision: UInt64 = 0
    private var entries: [Entry] = [] { didSet { focusRevision &+= 1 } }
    private var switching = false { didSet { focusRevision &+= 1 } }
    private var newest = 0
    private var oldest = 0

    /// Windows that a transition rollback could not confirm in their previous state.
    /// Only ever grows, so compare it before and after an attempt.
    package private(set) var failedRollbacks = 0

    public init() {}

    private func nextRecency() -> Int {
        newest += 1
        return newest
    }

    /// Ranks below every existing window.
    private func lastRecency() -> Int {
        oldest -= 1
        return oldest
    }

    /// Members in the workspace's own focus order.
    private func ranked(in id: UUID) -> [Entry] {
        entries.filter { $0.isMember(of: id) }
            .sorted { ($0.recency[id] ?? .min) > ($1.recency[id] ?? .min) }
    }

    public var all: [Handle] { entries.map(\.handle) }

    public func owner(of window: Handle) -> UUID? {
        entries.first { $0.handle === window }?.workspace
    }

    /// True only for a tracked handle without an outstanding minimization.
    public func unowned(_ handle: Handle) -> Bool {
        entries.first { $0.handle === handle }?.state == .unowned
    }

    /// Recovery may only add a previously unclaimed, verified canonical handle.
    /// Never change an existing owner, pin, hidden state or focus order.
    package func recover(_ window: Handle, in project: UUID, pin: Bool) throws {
        guard !switching else { throw Failure.busy }
        guard owner(of: window) == nil else { throw Failure.invalidMove }
        let entry = Entry(window, in: project, recency: lastRecency())
        entry.pinned = pin
        entries.append(entry)
    }

    public func bind(_ window: Handle, to id: UUID) {
        guard !switching else { return }
        if let entry = entries.first(where: { $0.handle === window }) {
            guard !entry.pinned, entry.shares.isEmpty, entry.workspace != id else { return }
            entry.workspace = id
            entry.recency = [:]
            touch(window)
        } else {
            entries.insert(Entry(window, in: id, recency: nextRecency()), at: 0)
        }
    }

    /// Detach closed handles or handles already released by the caller.
    public func detach(_ window: Handle) {
        guard !switching else { return }
        entries.removeAll { $0.handle === window }
    }

    /// Moves the window first in the global order. In a given member workspace, only that
    /// workspace's focus order changes. Otherwise it moves up in every workspace it belongs to.
    public func touch(_ window: Handle, in workspace: UUID? = nil) {
        guard let index = entries.firstIndex(where: { $0.handle === window }) else { return }
        let entry = entries.remove(at: index)
        let value = nextRecency()
        if let workspace, entry.isMember(of: workspace) {
            entry.recency[workspace] = value
        } else {
            for id in entry.shares.union([entry.workspace]) { entry.recency[id] = value }
        }
        entries.insert(entry, at: 0)
    }

    /// Skip the verified focus lookup unless a matching process owns a window
    /// that can move up. A pinned window still contributes to its owner's order.
    package func rememberFocus(in workspace: UUID, belongs: (Handle) -> Bool, focused: () -> Handle?) {
        guard !switching else { return }
        let start = focusRevision
        let settled = settledFront(in: workspace)
        let canPromote = entries.contains { entry in
            focusRevision == start && entry !== settled && entry.isMember(of: workspace) && belongs(entry.handle)
        }
        // Each callback can reenter the group, even detaching and reattaching
        // the very same handle. Discard its result if the group changed.
        guard canPromote, focusRevision == start,
              let handle = focused(), focusRevision == start,
              settled?.handle !== handle, isMember(handle, of: workspace),
              belongs(handle), focusRevision == start else { return }
        touch(handle, in: workspace)
    }

    /// The window that is already first both globally and in the workspace, if any.
    /// A shared window can lead the global order after being used elsewhere.
    private func settledFront(in id: UUID) -> Entry? {
        guard let first = entries.first, first === ranked(in: id).first else { return nil }
        return first
    }

    /// A keyboard command needs the focused window's screen even for an unlinked
    /// window. Verify the same handle after the potentially blocking frame read.
    package func focusedDisplay<Display>(
        in workspace: UUID, candidate: () -> Handle?, display: (Handle) -> Display?,
        verified: (Handle) -> Bool, fallback: () -> Display?
    ) -> Display? {
        let start = focusRevision
        guard !switching, let handle = candidate() else { return fallback() }
        let screen = display(handle)
        guard let result = screen ?? fallback() else { return nil }
        // Verify after screen resolution. A failed check can use the fallback,
        // never the stale candidate's screen or a second window lookup.
        guard verified(handle) else { return screen == nil ? result : fallback() }

        // Even a detach and reattach of the same handle invalidates promotion.
        if focusRevision == start, isMember(handle, of: workspace),
           settledFront(in: workspace)?.handle !== handle {
            touch(handle, in: workspace)
        }
        return result
    }

    /// Owned windows only. Use members(in:) to include windows shared from another owner.
    public func windows(in id: UUID) -> [Handle] {
        entries.filter { $0.workspace == id }.map(\.handle)
    }

    /// Owned and shared windows in this workspace's focus order, each listed once. Excludes foreign pins.
    package func members(in id: UUID) -> [Handle] {
        ranked(in: id).map(\.handle)
    }

    package func isMember(_ handle: Handle, of id: UUID) -> Bool {
        entries.first { $0.handle === handle }?.isMember(of: id) == true
    }

    /// Additional workspaces, without the owner.
    package func shares(of handle: Handle) -> Set<UUID> {
        entries.first { $0.handle === handle }?.shares ?? []
    }

    /// The user may bring back a window that Reprise minimized. A fresh read that shows it ends the
    /// obligation to restore it. An uncertain window is never settled, since a hide may still land.
    package func settleRestored(_ handle: Handle, read: (Handle) throws -> Bool) throws {
        guard !switching else { throw Failure.busy }
        guard let entry = entries.first(where: { $0.handle === handle }) else { throw Failure.invalidShare }
        guard entry.state != .unowned else { return }
        guard entry.state == .owned, try !read(handle) else { throw Failure.unconfirmedWrite }
        // The read can block and reenter the group.
        guard !switching, entry.state == .owned, entries.contains(where: { $0 === entry }) else { throw Failure.busy }
        entry.state = .unowned
    }

    /// Only the owner can change sharing, and only while the window has no outstanding
    /// Dock change. Ending a share also forgets its zone, and the last one forgets all zones.
    package func setShared(_ handle: Handle, with target: UUID, _ value: Bool, in owner: UUID) throws {
        guard !switching else { throw Failure.busy }
        guard target != owner, let entry = entries.first(where: { $0.handle === handle }),
              entry.workspace == owner, !entry.pinned, entry.state == .unowned
        else { throw Failure.invalidShare }
        guard entry.shares.contains(target) != value else { return }
        focusRevision &+= 1
        if value {
            entry.shares.insert(target)
            // Sharing is not use. Keep the target's own most recent window first.
            entry.recency[target] = lastRecency()
        } else {
            entry.shares.remove(target)
            entry.recency[target] = nil
            entry.zones[target] = nil
            if entry.shares.isEmpty { entry.zones = [:] }
        }
    }

    package func zone(of handle: Handle, in id: UUID) -> SharedZone? {
        entries.first { $0.handle === handle }?.zones[id]
    }

    /// Zones exist only for a shared window, in workspaces where it is a member.
    package func setZone(_ zone: SharedZone?, for handle: Handle, in id: UUID, owner: UUID) throws {
        guard !switching else { throw Failure.busy }
        guard let entry = entries.first(where: { $0.handle === handle }), entry.workspace == owner,
              !entry.shares.isEmpty, entry.isMember(of: id) else { throw Failure.invalidShare }
        entry.zones[id] = zone
    }

    /// The caller supplies the active workspace. Only the owner can change a global pin.
    /// Resolve outstanding Dock changes before allowing a window to skip transitions.
    public func setPinned(_ handle: Handle, _ value: Bool, in workspace: UUID) throws {
        guard !switching else { throw Failure.busy }
        guard let entry = entries.first(where: { $0.handle === handle }),
              entry.workspace == workspace, entry.state == .unowned,
              !value || entry.shares.isEmpty else { throw Failure.invalidPin }
        if entry.pinned != value { focusRevision &+= 1 }
        entry.pinned = value
    }

    public func isPinned(_ handle: Handle) -> Bool {
        entries.first { $0.handle === handle }?.pinned == true
    }

    /// Eligible windows in focus order. Check actual minimization before raising one.
    public func visibleWindows(in id: UUID) -> [Handle] {
        entries.filter { $0.isMember(of: id) || $0.pinned }.map(\.handle)
    }

    /// The caller verifies focus and supplies the active source. Transfer only after hiding succeeds.
    public func move(
        _ handle: Handle, from source: UUID, to target: UUID,
        read: (Handle) throws -> Bool, write: (Handle, Bool) throws -> Void
    ) throws {
        guard !switching else { throw Failure.busy }
        guard source != target, let entry = entries.first(where: { $0.handle === handle }),
              entry.workspace == source, !entry.pinned, entry.shares.isEmpty else { throw Failure.invalidMove }
        switching = true
        defer { switching = false }
        guard try !read(handle) else { throw Failure.invalidMove }

        entry.state = .uncertain
        var pendingHide = true
        do {
            try write(handle, true)
            pendingHide = false
            guard try read(handle) else { throw Failure.unconfirmedWrite }
        } catch {
            // A throwing setter may still minimize after the rollback read.
            recover(entry, to: false, pendingHide: pendingHide, read: read, write: write)
            throw error
        }
        entry.state = .owned
        entry.workspace = target
        entry.recency = [:]
        touch(handle)
    }

    /// Writes and verifies one window at a time.
    public func transition(
        to id: UUID, read: (Handle) throws -> Bool,
        write: (Handle, Bool) throws -> Void, commit: () throws -> Void
    ) throws {
        try performTransition(
            to: id, excluding: [], batched: false, read: read,
            begin: { handle, hide in
                try write(handle, hide)
                return {}
            },
            write: write, commit: commit
        )
    }

    /// Starts every necessary action before confirming any of them. The begin
    /// closure starts one action and returns a completion that waits for it. Each
    /// completion runs at most once, and always before any rollback write.
    ///
    /// Excluded handles are neither read nor changed. The caller handles their
    /// visibility. Excluding a handle with an outstanding minimization throws
    /// before anything changes.
    public func transitionBatched(
        to id: UUID, excluding: Set<ObjectIdentifier> = [],
        read: (Handle) throws -> Bool,
        begin: (Handle, Bool) throws -> (@MainActor () throws -> Void)?,
        write: (Handle, Bool) throws -> Void, commit: () throws -> Void
    ) throws {
        try performTransition(
            to: id, excluding: excluding, batched: true, read: read,
            begin: begin, write: write, commit: commit
        )
    }

    private func performTransition(
        to id: UUID, excluding: Set<ObjectIdentifier>, batched: Bool,
        read: (Handle) throws -> Bool,
        begin: (Handle, Bool) throws -> (@MainActor () throws -> Void)?,
        write: (Handle, Bool) throws -> Void, commit: () throws -> Void
    ) throws {
        guard !switching else { throw Failure.busy }
        let excluded = entries.filter { excluding.contains(ObjectIdentifier($0.handle)) }
        guard excluded.allSatisfy({ $0.state == .unowned }) else { throw Failure.invalidExclusion }
        switching = true
        defer { switching = false }
        func eligible(_ entry: Entry) -> Bool {
            !entry.pinned && !excluding.contains(ObjectIdentifier(entry.handle))
        }
        let outgoing = entries.filter { eligible($0) && !$0.isMember(of: id) }
        let incoming = ranked(in: id).filter { eligible($0) && $0.state != .unowned }
        var changes: [Change] = []
        do {
            // Restore the most recently used incoming window last.
            for entry in outgoing + incoming.reversed() {
                let hide = !entry.isMember(of: id)
                let before = try read(entry.handle)
                if !before { entry.state = .unowned }
                guard hide != before else { continue }
                // A throwing setter may already have changed the window.
                let change = Change(entry, hide: hide)
                changes.append(change)
                entry.state = .uncertain
                guard let finish = try begin(entry.handle, hide) else {
                    // A manual change won the race between our read and the setter.
                    changes.removeLast()
                    entry.state = .unowned
                    continue
                }
                change.finish = finish
                if !batched { try confirm(change, read: read) }
            }
            if batched {
                for change in changes { try confirm(change, read: read) }
            }
            try commit()
        } catch {
            // Let every started action settle so none can race a rollback write.
            for change in changes { try? settle(change) }
            for change in changes.reversed() {
                if !recover(change.entry, to: !change.hide, pendingHide: change.mayHideLater,
                            read: read, write: write) {
                    failedRollbacks += 1
                }
            }
            throw error
        }
    }

    /// Runs an outstanding completion once. A failed hide may still finish later.
    private func settle(_ change: Change) throws {
        guard let finish = change.finish else { return }
        change.finish = nil
        try finish()
        change.mayHideLater = false
    }

    private func confirm(_ change: Change, read: (Handle) throws -> Bool) throws {
        try settle(change)
        guard try read(change.entry.handle) == change.hide else { throw Failure.unconfirmedWrite }
        change.entry.state = change.hide ? .owned : .unowned
    }

    /// A failed read cannot establish visibility. Retain the obligation for retry.
    /// Two external changes between observations cannot be distinguished here.
    /// Returns whether the last read confirmed the requested state.
    @discardableResult
    private func recover(
        _ entry: Entry, to minimized: Bool, pendingHide: Bool = false, read: (Handle) throws -> Bool,
        write: (Handle, Bool) throws -> Void
    ) -> Bool {
        guard var current = try? read(entry.handle) else {
            entry.state = .uncertain
            return false
        }
        // A throwing setter may finish after this rollback read. Keep just
        // that handle eligible for reconciliation on the next visit or exit.
        var mayHideLater = pendingHide
        if current != minimized {
            mayHideLater = false
            do { try write(entry.handle, minimized) }
            catch { mayHideLater = minimized }
            guard let actual = try? read(entry.handle) else {
                entry.state = .uncertain
                return false
            }
            current = actual
        }
        entry.state = current ? .owned : (mayHideLater ? .uncertain : .unowned)
        return current == minimized
    }

    /// Returns the number of handles still minimized by Reprise or unverified.
    public func releaseAll(
        read: (Handle) throws -> Bool, write: (Handle, Bool) throws -> Void
    ) -> Int {
        let pending = entries.filter { $0.state != .unowned }
        guard !switching else { return pending.count }
        switching = true
        defer { switching = false }
        for entry in pending {
            recover(entry, to: false, read: read, write: write)
        }
        return pending.filter { $0.state != .unowned }.count
    }
}
