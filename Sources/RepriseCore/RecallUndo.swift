import CoreGraphics

/// A6. One synthetic recall on one display, with history scoped to the destination.
/// Keep only frame changes. Document contents never pass through the transaction.
final class RecallUndo {
    typealias Window = WorkspaceModel.WindowID
    enum Failure: Error {
        case invalidTarget
        case unreadableFrame
        case placement(failed: Window, restored: Set<Window>, remaining: Set<Window>, unreachable: Set<Window>)
    }

    private struct Change {
        let window: Window
        let before: CGRect
        let applied: CGRect
    }

    private let origin: WorkspaceModel.WorkspaceID
    private let destination: WorkspaceModel.WorkspaceID
    private let focus: Window?
    private let changes: [Change]
    private var corrected: Set<Window> = []
    private var consumed = false

    init(
        switching model: inout WorkspaceModel, to destination: WorkspaceModel.WorkspaceID,
        moves: [WorkspaceModel.Move], within screen: CGRect, history: inout Recall.History,
        read: (Window) -> CGRect?, write: (Window, CGRect) -> Bool
    ) throws(Failure) {
        guard model.names[destination] != nil, !moves.isEmpty,
              moves.allSatisfy({ model.owners[$0.window] == destination }) else { throw .invalidTarget }
        origin = model.active
        focus = model.focus
        self.destination = destination
        changes = moves.compactMap { move in
            read(move.window).map { Change(window: move.window, before: $0, applied: move.frame) }
        }
        guard changes.count == moves.count else { throw .unreadableFrame }
        // Commit the switch only on success. Switching back would clear pending focus.
        var proposed = model
        proposed.switchTo(destination)
        let report = proposed.place(moves, within: screen, read: read, write: write)
        if let failed = report.failed {
            throw .placement(failed: failed, restored: report.restored,
                             remaining: report.remaining, unreachable: report.unreachable)
        }
        model = proposed
        history.record(.automatic)
    }

    /// The user may drag away and back to the same coordinates.
    func completedDrag(_ window: Window, layout: Recall.Layout, visit: Int, history: inout Recall.History) {
        guard !consumed, changes.contains(where: { $0.window == window }) else { return }
        corrected.insert(window)
        history.record(.completedDrag(layout, visit: visit))
    }

    /// Returns skipped or failed windows. A stale or consumed transaction cannot switch focus.
    func undo(
        in model: inout WorkspaceModel, history: inout Recall.History,
        read: (Window) -> CGRect?, write: (Window, CGRect) -> Bool
    ) -> Set<Window>? {
        guard !consumed, model.active == destination, model.names[origin] != nil else { return nil }
        consumed = true
        var skipped: Set<Window> = []
        for change in changes.reversed() {
            let id = change.window
            guard model.owners[id] == destination, !corrected.contains(id),
                  read(id) == change.applied, write(id, change.before), read(id) == change.before else {
                skipped.insert(id)
                continue
            }
        }
        model.switchTo(origin)
        if let focus { model.select(focus) }
        history.record(.undo)
        return skipped
    }
}
