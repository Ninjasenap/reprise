import Foundation
import RepriseMac

/// Serializes profile launches. A newer request or an edit cancels one that has not been handed off.
@MainActor
final class ProfileController {
    private let store: ProfileStore
    private let launcher: ProfileLauncher
    private var task: Task<Void, Never>?
    /// Edge processes that were already running when Reprise started. Their window links are unknown.
    private let atStart: Set<ProfileLauncher.Running>
    /// The Edge processes that were running when each workspace last had a window requested.
    private var requested: [UUID: Set<ProfileLauncher.Running>] = [:]
    private var noticed: Set<UUID> = []
    let access: EdgeFolderAccess

    /// Create during startup, since `atStart` is recorded here.
    init(store: ProfileStore, launcher: ProfileLauncher, access: EdgeFolderAccess = EdgeFolderAccess()) {
        self.store = store
        self.access = access
        self.launcher = launcher
        atStart = launcher.running()
    }

    enum Alongside: Equatable {
        case allowed
        /// A window has already been requested for this workspace while the same Edge was running.
        case used
        /// Edge has been running since before Reprise, so a window may already exist.
        case unknown
    }

    /// Whether a switch may open a window next to a running Edge. `isolated` holds the processes
    /// of project browsers, which never contain an ordinary profile.
    func alongside(_ workspace: UUID, isolated: Set<pid_t>) -> Alongside {
        let running = launcher.running().filter { !isolated.contains($0.pid) }
        guard running.isDisjoint(with: atStart) else { return .unknown }
        guard let before = requested[workspace], !running.isEmpty else { return .allowed }
        // The list of processes can lag behind a launch. Treat what appears first as that launch.
        if before.isEmpty {
            requested[workspace] = running
            return .used
        }
        return running.isDisjoint(with: before) ? .allowed : .used
    }

    var edgeRunning: Bool { !launcher.running().isEmpty }

    /// Existence only, as before a launch.
    func check(_ directory: ProfileDirectory) throws { try launcher.check(directory) }

    /// True once for each workspace.
    func shouldNotice(_ workspace: UUID) -> Bool { noticed.insert(workspace).inserted }

    private func note(_ workspace: UUID, _ before: Set<ProfileLauncher.Running>, isolated: Set<pid_t>) {
        requested[workspace] = before.union(launcher.running()).filter { !isolated.contains($0.pid) }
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
        _ directory: ProfileDirectory, mode: ProfileLauncher.Mode, workspace: UUID, isolated: Set<pid_t>,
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
            let before = launcher.running()
            do {
                result = .success(try await launcher.launch(directory, mode: mode) {
                    !Task.isCancelled && stillCurrent()
                })
                if case .success(.requested) = result { self.note(workspace, before, isolated: isolated) }
            } catch {
                result = .failure(error)
                // Edge may have opened a window anyway, so this also counts as a request.
                if error as? ProfileLauncher.Failure == .launch { self.note(workspace, before, isolated: isolated) }
            }
            switch result {
            case .success(.requested): self.access.record(nil)
            case .success(.alreadyRunning): break
            case .failure(let error): self.access.record(error)
            }
            guard !Task.isCancelled else { return }
            if case .failure(let error) = result, error as? ProfileLauncher.Failure == .stale { return }
            report(result)
        }
    }

    func waitForCurrent() async { await task?.value }
}
