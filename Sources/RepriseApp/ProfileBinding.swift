import AppKit
import ObjectiveC
import RepriseCore
import RepriseMac

enum ProfileBindingFailure: String, LocalizedError {
    case notEdge = "Välj först ett vanligt Edge-fönster och öppna menyn igen."
    case elsewhere = "Fönstret hör till en annan arbetsyta. Koppla det hit med Koppla eller lossa fönster först."

    var errorDescription: String? { rawValue }
}

/// Whether confirming would create a link or only annotate one that already exists.
enum ProfileBindingTarget: Equatable {
    case unlinked, linked

    /// Process-local values only. Profile locks are checked after the user confirms.
    /// `member` is true if the active workspace owns the window or shares it.
    static func assess(owner: UUID?, member: Bool, session: UUID?, ordinaryEdge: Bool) throws -> Self {
        guard session == nil else { throw Desktop.Problem.protectedProfile }
        guard owner == nil || member else { throw ProfileBindingFailure.elsewhere }
        guard ordinaryEdge else { throw ProfileBindingFailure.notEdge }
        return owner == nil ? .unlinked : .linked
    }
}

/// What the user confirmed during this run. It is never evidence of the profile Edge actually uses.
@MainActor
final class ProfileBindingLog<Handle: AnyObject> {
    private struct Entry {
        weak var handle: Handle?
        let workspace: UUID
        let profile: ProfileBook.Profile
    }

    private var entries: [Entry] = []

    func record(_ handle: Handle, workspace: UUID, profile: ProfileBook.Profile) {
        entries.removeAll { $0.handle == nil || ($0.handle === handle && $0.workspace == workspace) }
        entries.append(Entry(handle: handle, workspace: workspace, profile: profile))
    }

    /// Drops every entry whose window link or profile mapping no longer matches the confirmation.
    /// A shared window is confirmed separately in each workspace, since each has its own mapping.
    func confirmed(for handle: Handle, workspace: UUID, in book: ProfileBook,
                   isMember: (Handle, UUID) -> Bool) -> ProfileBook.Profile? {
        entries.removeAll { entry in
            guard let known = entry.handle else { return true }
            return !isMember(known, entry.workspace) || book.profile(for: entry.workspace) != entry.profile
        }
        return entries.first { $0.handle === handle && $0.workspace == workspace }?.profile
    }
}

@MainActor private var profileBindingLogKey: UInt8 = 0

extension AppDelegate {
    static func profileBindingMessage(_ profile: ProfileBook.Profile) -> String {
        """
        Sparat namn: \(profile.label)
        Profilmapp: \(profile.directory.name)

        Kontrollera profilen i det valda Edge-fönstret. På edge://version ska profilsökvägen sluta med \
        \(profile.directory.name). Namnet ovan är ditt eget i Reprise och kan skilja sig från namnet i Edge.

        Reprise kan inte avgöra vilken profil fönstret använder och sparar bara din bekräftelse tills \
        Reprise avslutas. Låsen för arbetsytornas separata Edge-profiler kontrolleras, men inga flikar, \
        titlar eller webbsidor läses.
        """
    }

    private var profileBindingLog: ProfileBindingLog<ManagedWindow> {
        if let known = objc_getAssociatedObject(self, &profileBindingLogKey) as? ProfileBindingLog<ManagedWindow> {
            return known
        }
        let created = ProfileBindingLog<ManagedWindow>()
        objc_setAssociatedObject(self, &profileBindingLogKey, created, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return created
    }

    /// `front` must be the window captured by `Desktop.front()` when the menu opened.
    func addProfileBinding(to menu: NSMenu, front: ManagedWindow?) {
        let section = submenu("Bekräfta Edge-profil för fönster", in: menu)
        func unavailable(_ reason: String) { add(reason, to: section) { _ in }.isEnabled = false }

        guard let book = try? profileController.load() else {
            return unavailable("Profilkopplingarna kunde inte läsas")
        }
        guard let profile = book.profile(for: desktop.active.id) else {
            return unavailable("Välj först en Edge-profil för arbetsytan")
        }
        guard let front else { return unavailable(ProfileBindingFailure.notEdge.rawValue) }
        let target: ProfileBindingTarget
        do { target = try profileBindingTarget(front) }
        catch { return unavailable(error.localizedDescription) }

        let name = "\(profile.label) (\(profile.directory.name))"
        if confirmedProfile(for: front, in: book) != nil {
            unavailable("Bekräftat av dig · \(name)")
            return
        }
        let manual = desktop.manualGeneration
        let display = displayGeneration
        let row = add(target == .linked ? "Bekräfta \(name)…" : "Bekräfta \(name) och koppla…", to: section) { owner in
            guard owner.desktop.manualGeneration == manual, owner.displayGeneration == display else {
                throw Desktop.Problem.changed
            }
            try owner.confirmProfileBinding(front, target: target, profile: profile, expected: book)
        }
        row.isEnabled = !opening && !modal && ManagedWindow.trusted
        row.toolTip = "Du kontrollerar själv profilen i Edge. Reprise kan inte verifiera den."
    }

    private func confirmedProfile(for window: ManagedWindow, in book: ProfileBook) -> ProfileBook.Profile? {
        profileBindingLog.confirmed(for: window, workspace: desktop.active.id, in: book) { known, workspace in
            !known.applicationEnded && self.desktop.sharing(for: known)?.includes(workspace) == true
        }
    }

    private func profileBindingTarget(_ window: ManagedWindow) throws -> ProfileBindingTarget {
        let state = desktop.sharing(for: window)
        let owner = state?.owner
        // needsProfileReview also rejects a second handle for a window that is already linked.
        let ordinary = owner == nil ? desktop.needsProfileReview(window) : desktop.browser.needsProfileCheck(window)
        return try .assess(owner: owner, member: state?.includes(desktop.active.id) == true,
                           session: desktop.browser.sessionOwner(of: window), ordinaryEdge: ordinary)
    }

    private func confirmProfileBinding(_ window: ManagedWindow, target: ProfileBindingTarget,
                                       profile: ProfileBook.Profile, expected book: ProfileBook) throws {
        guard !opening, !modal, window.stillFocused(), try profileBindingTarget(window) == target
        else { throw Desktop.Problem.changed }
        guard try profileController.load() == book else { throw ProfileStore.Failure.changed }
        let workspace = desktop.active
        let visit = desktop.visit
        let manual = desktop.manualGeneration
        let revision = desktop.revision
        let display = displayGeneration

        let checked = NSButton(checkboxWithTitle: "Jag har kontrollerat profilen i det här fönstret",
                               target: nil, action: nil)
        guard prompt("Använder Edge-fönstret \(profile.label) för \(workspace.name)?",
                     message: Self.profileBindingMessage(profile),
                     button: target == .linked ? "Bekräfta" : "Bekräfta och koppla",
                     cancel: true, option: checked) != nil else { return }
        guard checked.state == .on else {
            inform("Inget har ändrats. Markera att du har kontrollerat profilen.")
            return
        }

        // Let the confirmation panel return focus. Never substitute a different window.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.modal, !self.dial.visible, !self.palette.visible else { return }
            self.perform {
                guard try self.profileController.load() == book else { throw ProfileStore.Failure.changed }
                try self.desktop.confirmCatalogue()
                guard !self.opening, self.displayGeneration == display, self.desktop.visit == visit,
                      self.desktop.active.id == workspace.id, self.desktop.revision == revision,
                      self.desktop.manualGeneration == manual, window.stillFocused(),
                      // Last, since toggling a window that is already linked would detach it.
                      try self.profileBindingTarget(window) == target
                else { throw Desktop.Problem.changed }

                let result: String
                switch target {
                case .unlinked:
                    self.desktop.linkNotice = { [weak self] in self?.inform($0) }
                    result = " " + (try self.desktop.toggleBinding(window, allowProfileCheck: true))
                case .linked:
                    // The link may be old, so repeat the check for a workspace's own Edge profile.
                    guard self.desktop.browser.permitsOrdinaryBinding(
                        window, projects: self.desktop.book.projects.map(\.id)
                    ) else { throw Desktop.Problem.possibleProfile }
                    guard window.stillFocused() else { throw Desktop.Problem.noWindow }
                    result = ""
                }
                // Record only the exact handle that Desktop now holds.
                guard self.desktop.sharing(for: window)?.includes(workspace.id) == true else { throw Desktop.Problem.changed }
                self.profileBindingLog.record(window, workspace: workspace.id, profile: profile)
                self.inform("Du bekräftade \(profile.label) (\(profile.directory.name))." + result)
            }
        }
    }
}
