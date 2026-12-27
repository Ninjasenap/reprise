/// A dial holds typed targets, so a change of focus cannot redirect a move.
public enum DialAction: Equatable, Sendable {
    case switchTo(WorkspaceModel.WorkspaceID)
    case move(WorkspaceModel.WindowID, to: WorkspaceModel.WorkspaceID)
    case layout(ZoneLayout)
}

extension DialSelection where Action == DialAction {
    /// Consume the selection once, even if its original workspace is no longer
    /// active. The coordinator handles a layout request.
    public mutating func dispatch(
        from origin: WorkspaceModel.WorkspaceID,
        in model: inout WorkspaceModel,
        requestLayout: (ZoneLayout) -> Void
    ) -> DialAction? {
        guard let action = confirm(), model.active == origin else { return nil }
        switch action {
        case .switchTo(let destination):
            guard model.names[destination] != nil else { return nil }
            model.switchTo(destination)
        case .move(let window, to: let destination):
            guard model.owners[window] == origin, destination != origin,
                  model.names[destination] != nil else { return nil }
            model.move(window, to: destination)
        case .layout(let layout):
            requestLayout(layout)
        }
        return action
    }
}
