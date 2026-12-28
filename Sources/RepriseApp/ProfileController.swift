import Foundation
import RepriseMac

/// Serializes profile launches. A newer request or an edit cancels one that has not been handed off.
@MainActor
final class ProfileController {
    private let store: ProfileStore
    private let launcher: ProfileLauncher
    private var task: Task<Void, Never>?

    init(store: ProfileStore, launcher: ProfileLauncher) {
        self.store = store
        self.launcher = launcher
    }

    func load() throws -> ProfileBook { try store.load() }

    /// Apply one change to the exact value shown in the menu.
    func edit(_ expected: ProfileBook, _ change: (inout ProfileBook) throws -> Void) throws {
        var next = expected
        try change(&next)
        cancel()
        try store.save(next, expected: expected)
    }

    func cancel() { task?.cancel() }

    func launch(
        _ directory: ProfileDirectory, mode: ProfileLauncher.Mode,
        stillCurrent: @escaping @MainActor () -> Bool,
        report: @escaping @MainActor (Result<ProfileLauncher.Outcome, any Error>) -> Void
    ) {
        let previous = task
        previous?.cancel()
        let launcher = launcher
        task = Task { @MainActor in
            // An earlier handoff must finish before Edge can be judged absent.
            await previous?.value
            let result: Result<ProfileLauncher.Outcome, any Error>
            do {
                result = .success(try await launcher.launch(directory, mode: mode) {
                    !Task.isCancelled && stillCurrent()
                })
            } catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            if case .failure(let error) = result, error as? ProfileLauncher.Failure == .stale { return }
            report(result)
        }
    }

    func waitForCurrent() async { await task?.value }
}
