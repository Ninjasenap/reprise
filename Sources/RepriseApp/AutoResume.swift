import AppKit
import Foundation
import RepriseMac

extension ResumeStore {
    /// The one location of the approvals inside Reprise's data directory.
    init(directory: URL) {
        self.init(folder: directory.appendingPathComponent("Resume", isDirectory: true))
    }

    /// Withdraws one workspace's approval for one app. Without a matching approval nothing is
    /// created or written. Returns whether an approval was found.
    @discardableResult
    func withdraw(_ bundleID: String, from owner: UUID) throws -> Bool {
        // LaunchServices compares identifiers without regard to case.
        let id = bundleID.lowercased()
        let matches: (ResumeApp) -> Bool = { $0.workspace == owner && $0.bundleID.lowercased() == id }
        guard try load().contains(where: matches) else { return false }
        try update { $0.removeAll(where: matches) }
        return true
    }

    /// Exact identity. An unreadable list approves nothing.
    func stillApproves(_ app: ResumeApp) -> Bool {
        (try? load().contains(app)) == true
    }
}

extension Desktop {
    /// Call only for an explicit unlink, never when a window closes or is pruned. The app must not be
    /// opened and linked again by the owner's approval. Other workspaces keep theirs.
    func removeResumeOnDetach(_ window: ManagedWindow, owner: UUID) throws {
        // The exact process behind the handle, never a lookup by name. A copy outside the
        // Applications folder can share the identifier but can never have been approved.
        guard let app = NSWorkspace.shared.runningApplications.first(where: { window.belongs(to: $0) }),
              let id = app.bundleIdentifier, ResumePolicy.allows(id),
              let url = app.bundleURL, ResumePolicy.isStandardLocation(url) else { return }
        try ResumeStore(directory: linkDirectory).withdraw(id, from: owner)
    }
}
