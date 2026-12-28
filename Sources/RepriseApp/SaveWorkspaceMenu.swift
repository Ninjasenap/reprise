import AppKit
import RepriseCore
import RepriseMac

/// Any difference means that the workspace or its links may have changed during the review.
private struct SaveWorkspaceContext: Equatable {
    let visit: UUID, project: UUID, revision: Int64, manual: UInt64

    @MainActor
    init(_ desktop: Desktop) {
        visit = desktop.visit
        project = desktop.active.id
        revision = desktop.revision
        manual = desktop.manualGeneration
    }
}

@MainActor
private struct SaveWorkspaceCandidate {
    let window: ManagedWindow
    let bundleID: String
    let url: URL
    let pid: pid_t
    let shares: Set<UUID>
    let zones: [UUID: SharedZone]

    func matches(_ other: SaveWorkspaceCandidate) -> Bool {
        window === other.window && bundleID == other.bundleID && url == other.url && pid == other.pid
            && shares == other.shares && zones == other.zones
    }
}

private enum SaveWorkspaceInspection {
    case ready(SaveWorkspaceCandidate)
    case refused(SaveWorkspacePlan.Reason)
}

extension AppDelegate {
    /// One explicit save of the active workspace's links. Building the menu reads no window or file.
    func addSaveWorkspace(to menu: NSMenu) {
        guard desktop != nil else { return }
        let row = add("Spara arbetsytans kopplingar…", to: menu) { try $0.reviewSaveWorkspace() }
        row.isEnabled = !opening && !modal
        row.toolTip = "Nya kopplingar sparas automatiskt när det går. "
            + "Här kan du granska och spara arbetsytans redan kopplade fönster."
    }

    private func reviewSaveWorkspace() throws {
        guard !opening, !modal else { throw Desktop.Problem.changed }
        guard ManagedWindow.trusted else { throw Desktop.Problem.noPermission }
        let store = DurableStore(directory: URL.applicationSupportDirectory
            .appendingPathComponent("Reprise", isDirectory: true))
        try desktop.confirmCatalogue()
        let existing = try store.load()
        let context = SaveWorkspaceContext(desktop)

        var candidates: [SaveWorkspaceCandidate] = []
        var skipped: [SaveWorkspacePlan.Skipped] = []
        for window in desktop.menuSnapshot(display: nil, refresh: true).windows.map(\.handle) {
            switch inspectForSave(window, project: context.project) {
            case .ready(let candidate): candidates.append(candidate)
            case .refused(let reason): skipped.append(.init(name: window.appName, reason: reason))
            }
        }
        // The window checks can block on other processes.
        guard SaveWorkspaceContext(desktop) == context else { throw Desktop.Problem.changed }

        if !candidates.isEmpty { inform("Kontrollerar apparnas signaturer…") }
        Task { @MainActor [weak self, candidates, refused = skipped] in
            var skipped = refused
            var captured: [SaveWorkspacePlan.Captured] = []
            for candidate in candidates {
                let workspace = context.project
                let id = candidate.bundleID, url = candidate.url, pid = candidate.pid
                let app = try? await Task.detached(priority: .userInitiated) {
                    try ResumeSignature.capture(workspace: workspace, bundleID: id, at: url, pid: pid)
                }.value
                let name = candidate.window.appName
                guard let app else {
                    skipped.append(.init(name: name, reason: .signature))
                    continue
                }
                guard let link = DurableLink(app: app, shares: candidate.shares, zones: candidate.zones) else {
                    skipped.append(.init(name: name, reason: .invalid))
                    continue
                }
                captured.append(.init(name: name, link: link))
            }
            guard let self else { return }
            // An open dialog would silently swallow the review or its error.
            guard !self.modal, !self.opening else {
                self.inform("Inget sparades eftersom Reprise var upptaget. Försök igen.")
                return
            }
            self.perform {
                guard SaveWorkspaceContext(self.desktop) == context else { throw Desktop.Problem.changed }
                let projects = self.desktop.book.projects
                let plan = SaveWorkspacePlan(existing: existing, captured: captured, skipped: skipped,
                                             workspace: context.project,
                                             ownerName: { id in projects.first { $0.id == id }?.name })
                try self.approveSaveWorkspace(plan, existing: existing, candidates: candidates,
                                              context: context, store: store)
            }
        }
    }

    private func approveSaveWorkspace(_ plan: SaveWorkspacePlan, existing: [DurableLink],
                                      candidates: [SaveWorkspaceCandidate], context: SaveWorkspaceContext,
                                      store: DurableStore) throws {
        let project = desktop.active
        let projects = desktop.book.projects
        guard !plan.saved.isEmpty else {
            _ = prompt("Inga kopplingar att spara",
                       message: plan.skippedText ?? "Koppla först ett vanligt appfönster till \(project.name).",
                       button: "OK")
            return
        }
        guard prompt("Spara kopplingar för \(project.name)?",
                     message: plan.approvalText(workspaceName: { id in projects.first { $0.id == id }?.name }),
                     button: "Spara", cancel: true) != nil else { return }

        // Approval covers exactly the reviewed windows. Any doubt refuses the complete batch.
        guard SaveWorkspaceContext(desktop) == context else { throw Desktop.Problem.changed }
        let approved = Set(plan.saved.map { $0.link.app.bundleID })
        for candidate in candidates where approved.contains(candidate.bundleID) {
            guard case .ready(let current) = inspectForSave(candidate.window, project: context.project),
                  current.matches(candidate) else { throw Desktop.Problem.changed }
        }
        try desktop.confirmCatalogue()
        guard SaveWorkspaceContext(desktop) == context else { throw Desktop.Problem.changed }
        try Self.commitSaveWorkspace(plan, existing: existing, store: store) {
            desktop.allowRestoring($0, in: context.project)
        }
        let skipped = plan.skipped.isEmpty ? "" : " Överhoppade fönster: \(plan.skipped.count)."
        inform("Sparade kopplingar för \(project.name): \(plan.saved.count)." + skipped)
    }

    /// Lifts earlier unlink blocks for the approved apps only, and only once their rules are on disk.
    static func commitSaveWorkspace(_ plan: SaveWorkspacePlan, existing: [DurableLink], store: DurableStore,
                                    allow: (String) -> Void) throws {
        // Refused if the stored list no longer equals the reviewed one, even when nothing is rewritten.
        if plan.links != existing {
            try store.save(plan.links, replacing: existing)
        } else {
            guard try store.load() == existing else { throw DurableFailure.conflict }
        }
        for item in plan.saved { allow(item.link.app.bundleID) }
    }

    /// Read-only. Never raises, moves or launches anything, and reads no window title.
    private func inspectForSave(_ window: ManagedWindow, project: UUID) -> SaveWorkspaceInspection {
        guard let state = desktop.sharing(for: window) else { return .refused(.unseen) }
        let app = NSWorkspace.shared.runningApplications.first { window.belongs(to: $0) }
        let id = app?.bundleIdentifier
        let copies = id.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0).count } ?? 0
        // Ownership and pins are reported first, even if the process has just ended.
        if state.owner == project, !state.pinned, app == nil { return .refused(.unseen) }
        if let reason = SaveWorkspacePlan.refusal(
            owner: state.owner, active: project, pinned: state.pinned, reserved: state.reserved, bundleID: id,
            regular: app?.activationPolicy == .regular,
            standardLocation: app?.bundleURL.map(ResumePolicy.isStandardLocation) == true, copies: copies
        ) { return .refused(reason) }
        guard let app, let id, let url = app.bundleURL else { return .refused(.unseen) }
        switch ManagedWindow.soleWindow(in: app) {
        case .ambiguous: return .refused(.ambiguous)
        case .waiting: return .refused(.unseen)
        case .ready(let current):
            // The linked handle itself must be the app's only window, not a replacement for it.
            guard current.same(as: window), !app.isTerminated else { return .refused(.unseen) }
        }
        return .ready(.init(window: window, bundleID: id, url: url, pid: app.processIdentifier,
                            shares: state.workspaces, zones: state.zones))
    }
}
