import Foundation

/// Tracks canonical handles by reference identity. The caller owns handle
/// validation. The read and write closures use true for a minimized window.
@MainActor
public final class WindowGroup<Handle: AnyObject> {
    public enum Failure: Error { case busy, unconfirmedWrite, invalidMove }

    private enum Minimization { case unowned, owned, uncertain }

    private final class Entry {
        let handle: Handle
        var workspace: UUID
        var state = Minimization.unowned

        init(_ handle: Handle, in workspace: UUID) {
            self.handle = handle
            self.workspace = workspace
        }
    }

    private var entries: [Entry] = []
    private var switching = false

    public init() {}

    public var all: [Handle] { entries.map(\.handle) }

    public func owner(of window: Handle) -> UUID? {
        entries.first { $0.handle === window }?.workspace
    }

    public func bind(_ window: Handle, to id: UUID) {
        if let entry = entries.first(where: { $0.handle === window }) {
            guard entry.workspace != id else { return }
            entry.workspace = id
            touch(window)
        } else {
            entries.insert(Entry(window, in: id), at: 0)
        }
    }

    /// Detach closed handles or handles already released by the caller.
    public func detach(_ window: Handle) {
        entries.removeAll { $0.handle === window }
    }

    public func touch(_ window: Handle) {
        guard let index = entries.firstIndex(where: { $0.handle === window }) else { return }
        let entry = entries.remove(at: index)
        entries.insert(entry, at: 0)
    }

    public func windows(in id: UUID) -> [Handle] {
        entries.filter { $0.workspace == id }.map(\.handle)
    }

    /// The caller verifies focus and supplies the active source. Transfer only after hiding succeeds.
    public func move(
        _ handle: Handle, from source: UUID, to target: UUID,
        read: (Handle) throws -> Bool, write: (Handle, Bool) throws -> Void
    ) throws {
        guard !switching else { throw Failure.busy }
        guard source != target, let entry = entries.first(where: { $0.handle === handle }),
              entry.workspace == source else { throw Failure.invalidMove }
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
        touch(handle)
    }

    public func transition(
        to id: UUID, read: (Handle) throws -> Bool,
        write: (Handle, Bool) throws -> Void, commit: () throws -> Void
    ) throws {
        guard !switching else { throw Failure.busy }
        switching = true
        defer { switching = false }
        let outgoing = entries.filter { $0.workspace != id }
        let incoming = entries.filter { $0.workspace == id && $0.state != .unowned }
        var changes: [(entry: Entry, before: Bool)] = []
        var pendingHide: Entry?
        do {
            // Restore the most recently used incoming window last.
            for entry in outgoing + incoming.reversed() {
                let hide = entry.workspace != id
                let before = try read(entry.handle)
                if !before { entry.state = .unowned }
                guard hide != before else { continue }
                // A throwing setter may already have changed the window.
                changes.append((entry, before))
                entry.state = .uncertain
                if hide { pendingHide = entry }
                try write(entry.handle, hide)
                pendingHide = nil
                guard try read(entry.handle) == hide else { throw Failure.unconfirmedWrite }
                entry.state = hide ? .owned : .unowned
            }
            try commit()
        } catch {
            for change in changes.reversed() {
                recover(change.entry, to: change.before, pendingHide: change.entry === pendingHide,
                        read: read, write: write)
            }
            throw error
        }
    }

    /// A failed read cannot establish visibility. Retain the obligation for retry.
    /// Two external changes between observations cannot be distinguished here.
    private func recover(
        _ entry: Entry, to minimized: Bool, pendingHide: Bool = false, read: (Handle) throws -> Bool,
        write: (Handle, Bool) throws -> Void
    ) {
        guard var current = try? read(entry.handle) else {
            entry.state = .uncertain
            return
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
                return
            }
            current = actual
        }
        entry.state = current ? .owned : (mayHideLater ? .uncertain : .unowned)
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
