import Foundation

/// Thrown by a `begin` closure that has asked nothing of its window, so the window is exactly as it was. A
/// transition leaves such a window where it is and goes on. Any other error from `begin` may follow a request
/// whose outcome is unknown. For a linked window that stops the transition.
package struct UnissuedChange: LocalizedError {
    package let cause: any Error
    /// The window does not cover the desktop as it is, for example in a full screen Space of its own. Leaving
    /// it there when it should have been hidden is not a failure to report.
    package let outOfTheWay: Bool

    package init(cause: any Error, outOfTheWay: Bool = false) {
        self.cause = cause
        self.outOfTheWay = outOfTheWay
    }

    /// The reason keeps its own wording wherever it is shown.
    package var errorDescription: String? { cause.localizedDescription }
}

/// Tracks canonical handles by reference identity. The caller owns handle
/// validation. The read and write closures use true for a minimized window.
@MainActor
public final class WindowGroup<Handle: AnyObject> {
    public enum Failure: Error { case busy, unconfirmedWrite, invalidMove, invalidPin, invalidExclusion, invalidShare }

    private enum Minimization { case unowned, owned, uncertain }

    private final class Entry {
        let handle: Handle
        /// One of the linked workspaces, or nil without any link. Every link shows the window alike. The owner
        /// only matters for pins and moves, and passes on when it leaves.
        var workspace: UUID?
        var pinned = false
        var state = Minimization.unowned
        /// Additional linked workspaces only. The owner is never listed here.
        var shares: Set<UUID> = []
        /// Workspaces that show an unlinked window again in this run. Never linked, saved or listed.
        var guests: Set<UUID> = []
        /// An unlinked window that could not be hidden. Left alone until one of its workspaces is visited.
        var stuck = false
        /// An unlinked window that the current switch must not touch or ask about.
        var aside = false
        /// Zone choices for linked workspaces.
        var zones: [UUID: SharedZone] = [:]
        /// Focus recency for each workspace where the window is a member. Higher is more recent.
        var recency: [UUID: Int]
        /// Order of arrival. Zero until the entry is in the list.
        var serial = 0

        init(_ handle: Handle, in workspace: UUID?, recency: Int) {
            self.handle = handle
            self.workspace = workspace
            self.recency = workspace.map { [$0: recency] } ?? [:]
        }

        func isLinked(to id: UUID) -> Bool { workspace == id || shares.contains(id) }
        /// Linked or remembered. Decides visibility in a switch.
        func isMember(of id: UUID) -> Bool { isLinked(to: id) || guests.contains(id) }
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
    private var focusRevision: UInt64 = 0 { didSet { changed?() } }
    /// Called while links or focus order change, so it must only schedule work.
    package var changed: (() -> Void)?
    private var entries: [Entry] = [] {
        didSet {
            for entry in entries where entry.serial == 0 {
                arrivals += 1
                entry.serial = arrivals
            }
            focusRevision &+= 1
        }
    }
    private var arrivals = 0
    private var switching = false { didSet { focusRevision &+= 1 } }
    private var newest = 0
    private var oldest = 0

    /// Windows that a transition rollback could not confirm in their previous state.
    /// Only ever grows, so compare it before and after an attempt.
    package private(set) var failedRollbacks = 0

    /// Windows that the latest transition could not hide or show, linked or not. Each is as it was before the
    /// transition, with its links and with whatever Reprise still has to bring back.
    package private(set) var skipped: [Handle] = []

    /// Adds windows that the caller itself left as they were in the transition that has just ended, for example
    /// together with an app that did not answer.
    package func noteSkipped(_ handles: [Handle]) {
        guard !switching else { return }
        for handle in handles where isTracked(handle) && !skipped.contains(where: { $0 === handle }) {
            skipped.append(handle)
        }
    }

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

    /// Every tracked handle, including unlinked windows remembered in this run.
    public var all: [Handle] { entries.map(\.handle) }

    /// Handles with at least one link.
    package var linked: [Handle] { entries.filter { $0.workspace != nil }.map(\.handle) }

    package func isTracked(_ handle: Handle) -> Bool { entries.contains { $0.handle === handle } }

    /// Position in the order that windows became known. Focus never changes it.
    package func serial(of handle: Handle) -> Int { entries.first { $0.handle === handle }?.serial ?? 0 }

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
        if let entry = entries.first(where: { $0.handle === window }) {
            // A remembered window keeps its place in the focus order and any Dock obligation.
            link(entry, to: project)
            entry.pinned = pin
            return
        }
        let entry = Entry(window, in: project, recency: lastRecency())
        entry.pinned = pin
        entries.append(entry)
    }

    /// Links a tracked window that nobody has linked, also while it is in the Dock on Reprise's behalf.
    package func recover(_ window: Handle, in project: UUID, sharedWith others: Set<UUID>) throws {
        try recover(window, in: project, pin: false)
        guard let entry = entries.first(where: { $0.handle === window }) else { throw Failure.invalidMove }
        for id in others where id != project {
            entry.shares.insert(id)
            if entry.recency[id] == nil { entry.recency[id] = lastRecency() }
        }
    }

    private func link(_ entry: Entry, to id: UUID) {
        focusRevision &+= 1
        entry.workspace = id
        // From now on only links decide. A memory of another workspace would keep the window in view there.
        for guest in entry.guests where guest != id { entry.recency[guest] = nil }
        entry.guests = []
        if entry.recency[id] == nil { entry.recency[id] = lastRecency() }
    }

    /// Remembers an unlinked window for this run, in these workspaces only. It never becomes linked by itself.
    /// Without a workspace it is hidden at every switch and only brought back when Reprise quits or lets go of it.
    package func remember(_ handle: Handle, in workspaces: Set<UUID>) {
        guard !switching else { return }
        let entry: Entry
        if let known = entries.first(where: { $0.handle === handle }) {
            guard known.workspace == nil else { return }
            entry = known
        } else {
            entry = Entry(handle, in: nil, recency: 0)
            entries.append(entry)
        }
        focusRevision &+= 1
        for id in entry.guests.subtracting(workspaces) { entry.recency[id] = nil }
        for id in workspaces.subtracting(entry.guests) {
            entry.recency[id] = lastRecency()
            entry.stuck = false
        }
        entry.guests = workspaces
    }

    /// Tracked windows without any link.
    package var unlinked: [Handle] { entries.filter { $0.workspace == nil }.map(\.handle) }

    /// True for a linked window, or an unlinked one that belongs to some workspace in this run.
    package func hasPlace(_ handle: Handle) -> Bool {
        entries.first { $0.handle === handle }.map { $0.workspace != nil || !$0.guests.isEmpty } ?? false
    }

    /// This switch leaves these unlinked windows as they are. Each call replaces the previous choice.
    package func setAside(where matches: (Handle) -> Bool) {
        guard !switching else { return }
        for entry in entries where entry.workspace == nil { entry.aside = matches(entry.handle) }
    }

    package func isSetAside(_ handle: Handle) -> Bool {
        entries.contains { $0.handle === handle && $0.workspace == nil && ($0.aside || $0.stuck) }
    }

    /// Windows remembered in a removed workspace would otherwise stay in the Dock until Reprise quits.
    package func moveRemembered(from source: UUID, to target: UUID) {
        guard !switching, source != target else { return }
        focusRevision &+= 1
        for entry in entries where entry.guests.remove(source) != nil {
            entry.recency[source] = nil
            guard !entry.isMember(of: target) else { continue }
            entry.guests.insert(target)
            entry.recency[target] = lastRecency()
        }
    }

    /// Forgets unlinked windows that are visible. One in the Dock is kept until Reprise has brought it back.
    package func forgetRemembered() {
        guard !switching else { return }
        focusRevision &+= 1
        entries.removeAll { $0.workspace == nil && $0.state == .unowned }
        for entry in entries where entry.workspace != nil { entry.guests = [] }
    }

    /// Ends the link to one workspace only. Another linked workspace takes over as owner. Returns false if
    /// the window was not linked there.
    @discardableResult
    package func unlink(_ handle: Handle, from id: UUID) throws -> Bool {
        guard !switching else { throw Failure.busy }
        guard let entry = entries.first(where: { $0.handle === handle }), entry.isLinked(to: id) else { return false }
        guard !entry.pinned else { throw Failure.invalidPin }
        focusRevision &+= 1
        entry.shares.remove(id)
        entry.guests.remove(id)
        entry.zones[id] = nil
        entry.recency[id] = nil
        if entry.workspace == id {
            entry.workspace = entry.shares.max { (entry.recency[$0] ?? .min) < (entry.recency[$1] ?? .min) }
            if let next = entry.workspace { entry.shares.remove(next) }
        }
        // Keep the handle while Reprise still has to bring the window back.
        if entry.workspace == nil, entry.guests.isEmpty, entry.state == .unowned {
            entries.removeAll { $0 === entry }
        }
        return true
    }

    /// Minimizes a window whose link to the active workspace has just ended. If it is linked elsewhere, Reprise
    /// has to show it there again. Otherwise it is the user's own window in the Dock.
    package func putAway(_ handle: Handle, read: (Handle) throws -> Bool, write: (Handle, Bool) throws -> Void) throws {
        guard !switching else { throw Failure.busy }
        guard let entry = entries.first(where: { $0.handle === handle }) else {
            try write(handle, true)
            guard try read(handle) else { throw Failure.unconfirmedWrite }
            return
        }
        switching = true
        defer { switching = false }
        if try !read(handle) {
            entry.state = .uncertain
            var pendingHide = true
            do {
                try write(handle, true)
                pendingHide = false
                guard try read(handle) else { throw Failure.unconfirmedWrite }
            } catch {
                recover(entry, to: false, pendingHide: pendingHide, read: read, write: write)
                throw error
            }
        }
        entry.state = .owned
    }

    /// The user minimized this window, which ended its link to one workspace. Any other linked workspace still
    /// shows it. The caller has just read that it is minimized.
    package func claimMinimized(_ handle: Handle) {
        guard !switching, let entry = entries.first(where: { $0.handle === handle }),
              entry.workspace != nil, !entry.pinned, entry.state == .unowned else { return }
        entry.state = .owned
    }

    public func bind(_ window: Handle, to id: UUID) {
        guard !switching else { return }
        if let entry = entries.first(where: { $0.handle === window }) {
            guard !entry.pinned, entry.shares.isEmpty, entry.workspace != id else { return }
            if let previous = entry.workspace { entry.recency[previous] = nil }
            entry.zones = [:]
            link(entry, to: id)
            touch(window, in: id)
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
            for id in entry.shares.union(entry.guests).union([entry.workspace].compactMap { $0 }) {
                entry.recency[id] = value
            }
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
              settled?.handle !== handle, isPresent(handle, in: workspace),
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
        if focusRevision == start, isPresent(handle, in: workspace),
           settledFront(in: workspace)?.handle !== handle {
            touch(handle, in: workspace)
        }
        return result
    }

    /// Owned windows only. Use members(in:) to include windows shared from another owner.
    public func windows(in id: UUID) -> [Handle] {
        entries.filter { $0.workspace == id }.map(\.handle)
    }

    /// Linked windows in this workspace's focus order, each listed once. Excludes foreign pins.
    package func members(in id: UUID) -> [Handle] {
        ranked(in: id).filter { $0.isLinked(to: id) }.map(\.handle)
    }

    /// Linked and remembered windows in this workspace's focus order.
    package func present(in id: UUID) -> [Handle] {
        ranked(in: id).map(\.handle)
    }

    /// Linked to the workspace.
    package func isMember(_ handle: Handle, of id: UUID) -> Bool {
        entries.first { $0.handle === handle }?.isLinked(to: id) == true
    }

    /// Linked to the workspace or remembered there.
    package func isPresent(_ handle: Handle, in id: UUID) -> Bool {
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

    /// Links the window to one more workspace, or ends that link. `source` is a workspace where the window is
    /// already linked. A new link needs a window without an outstanding Dock change. `away` also allows one that
    /// Reprise has put in the Dock, for a workspace that is not active. A switch there brings it back.
    package func setShared(_ handle: Handle, with target: UUID, _ value: Bool, in source: UUID, away: Bool = false) throws {
        guard !switching else { throw Failure.busy }
        guard target != source, let entry = entries.first(where: { $0.handle === handle }),
              entry.isLinked(to: source), !entry.pinned else { throw Failure.invalidShare }
        guard entry.isLinked(to: target) != value else { return }
        guard value else { try unlink(handle, from: target); return }
        guard entry.state == .unowned || away && entry.state == .owned else { throw Failure.invalidShare }
        focusRevision &+= 1
        entry.shares.insert(target)
        entry.guests.remove(target)
        // Sharing is not use. Keep the target's own most recent window first.
        entry.recency[target] = lastRecency()
    }

    package func zone(of handle: Handle, in id: UUID) -> SharedZone? {
        entries.first { $0.handle === handle }?.zones[id]
    }

    /// Each linked workspace has its own zone.
    package func setZone(_ zone: SharedZone?, for handle: Handle, in id: UUID) throws {
        guard !switching else { throw Failure.busy }
        guard let entry = entries.first(where: { $0.handle === handle }), entry.isLinked(to: id)
        else { throw Failure.invalidShare }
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
        entries.filter { $0.isLinked(to: id) || $0.pinned }.map(\.handle)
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
        entry.recency[source] = nil
        entry.zones = [:]
        link(entry, to: target)
        touch(handle, in: target)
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
    /// A window that cannot be read, or whose `begin` throws an `UnissuedChange`, was asked nothing. It is left
    /// as it is and listed in `skipped`, linked or not, and the transition goes on. A linked window stops the
    /// transition and rolls it back only after a request whose outcome is unknown, as does a failed commit.
    ///
    /// Excluded handles are neither read nor changed. The caller handles their
    /// visibility. Excluding a handle with an outstanding minimization throws
    /// before anything changes.
    /// `only` limits the change to these windows and leaves every other one as it is.
    public func transitionBatched(
        to id: UUID, excluding: Set<ObjectIdentifier> = [], only: Set<ObjectIdentifier>? = nil,
        read: (Handle) throws -> Bool,
        begin: (Handle, Bool) throws -> (@MainActor () throws -> Void)?,
        write: (Handle, Bool) throws -> Void, commit: () throws -> Void
    ) throws {
        try performTransition(
            to: id, excluding: excluding, only: only, batched: true, read: read,
            begin: begin, write: write, commit: commit
        )
    }

    private func performTransition(
        to id: UUID, excluding: Set<ObjectIdentifier>, only: Set<ObjectIdentifier>? = nil, batched: Bool,
        read: (Handle) throws -> Bool,
        begin: (Handle, Bool) throws -> (@MainActor () throws -> Void)?,
        write: (Handle, Bool) throws -> Void, commit: () throws -> Void
    ) throws {
        guard !switching else { throw Failure.busy }
        let excluded = entries.filter { excluding.contains(ObjectIdentifier($0.handle)) }
        guard excluded.allSatisfy({ $0.state == .unowned }) else { throw Failure.invalidExclusion }
        switching = true
        skipped = []
        defer { switching = false }
        func eligible(_ entry: Entry) -> Bool {
            !entry.pinned && !excluding.contains(ObjectIdentifier(entry.handle))
                && only?.contains(ObjectIdentifier(entry.handle)) != false
        }
        for entry in entries where entry.isMember(of: id) { entry.stuck = false }
        let outgoing = entries.filter { eligible($0) && !$0.isMember(of: id) && !(($0.stuck || $0.aside) && $0.workspace == nil) }
        let incoming = ranked(in: id).filter { eligible($0) && $0.state != .unowned }
        var changes: [Change] = []
        do {
            // Restore the most recently used incoming window last.
            for entry in outgoing + incoming.reversed() {
                let hide = !entry.isMember(of: id)
                let before: Bool
                do { before = try read(entry.handle) } catch {
                    // Nothing has been asked of the window, so it is as it was and keeps what Reprise owes it.
                    leave(entry, hide: hide)
                    continue
                }
                if !before { entry.state = .unowned }
                guard hide != before else { continue }
                let prior = entry.state
                // A throwing setter may already have changed the window.
                let change = Change(entry, hide: hide)
                changes.append(change)
                entry.state = .uncertain
                var begun = false
                do {
                    guard let finish = try begin(entry.handle, hide) else {
                        // A manual change won the race between our read and the setter.
                        changes.removeLast()
                        entry.state = .unowned
                        continue
                    }
                    begun = true
                    change.finish = finish
                    if !batched { try confirm(change, read: read) }
                } catch let refusal as UnissuedChange where !begun {
                    // No request was issued, so there is nothing to confirm and nothing to take back.
                    changes.removeLast()
                    entry.state = prior
                    if !(refusal.outOfTheWay && hide) { leave(entry, hide: hide) }
                } catch {
                    guard entry.workspace == nil else { throw error }
                    changes.removeLast()
                    skip(entry, change, hide: hide, read: read, write: write)
                }
            }
            if batched {
                for change in changes {
                    do { try confirm(change, read: read) } catch {
                        guard change.entry.workspace == nil else { throw error }
                        changes.removeAll { $0 === change }
                        skip(change.entry, change, hide: change.hide, read: read, write: write)
                    }
                }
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

    /// An unlinked window never stops a switch, even after a request. Take the request back and report it.
    private func skip(_ entry: Entry, _ change: Change, hide: Bool, read: (Handle) throws -> Bool,
                      write: (Handle, Bool) throws -> Void) {
        try? settle(change)
        recover(entry, to: !hide, pendingHide: change.mayHideLater, read: read, write: write)
        leave(entry, hide: hide)
    }

    /// Reports a window that stays as it is. It keeps its links and its state: one that Reprise put in the Dock
    /// is still brought back by a later visit or at quit, and one that was in view is still nobody's to restore.
    private func leave(_ entry: Entry, hide: Bool) {
        // Asking an unlinked window again at every switch would delay them all. A linked one is asked again.
        if entry.workspace == nil { entry.stuck = hide }
        skipped.append(entry.handle)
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
