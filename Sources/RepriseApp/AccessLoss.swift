import RepriseMac

/// What one look at the permission for window control means, compared with the look before it.
enum AccessChange: Equatable {
    case granted
    /// The watches on other apps report nothing from now on, and stay silent when access comes back. They are
    /// stopped here, so that a grant makes new ones.
    case lost

    static func of(trusted: Bool, wasTrusted: Bool) -> AccessChange? {
        guard trusted != wasTrusted else { return nil }
        return trusted ? .granted : .lost
    }
}

/// Notices when window control is taken away while Reprise runs, since macOS sends no public notification for it.
/// Without this a loss was seen only at the next shortcut or menu, and one that was given back before that was never
/// seen at all. Reads the granted state only. A loss and a grant within one interval still pass unseen.
@MainActor
final class AccessLossWatch {
    private let interval: Duration
    private let trusted: @MainActor () -> Bool
    private var watch: Task<Void, Never>?

    init(interval: Duration = .seconds(2), trusted: @escaping @MainActor () -> Bool = { ManagedWindow.trusted }) {
        self.interval = interval
        self.trusted = trusted
    }

    /// Does nothing without access, or while a wait is in progress. Reports once and then stops.
    func waitForLoss(_ lost: @escaping @MainActor () -> Void) {
        guard watch == nil, trusted() else { return }
        watch = Task { [weak self] in
            while let interval = self?.interval {
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self, !Task.isCancelled else { return }
                if !self.trusted() {
                    self.watch = nil
                    lost()
                    return
                }
            }
        }
    }

    func stopWaiting() {
        watch?.cancel()
        watch = nil
    }
}
