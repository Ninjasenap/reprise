import AppKit
import ObjectiveC
import RepriseCore
import RepriseMac

@MainActor private var profileControllerKey: UInt8 = 0

extension AppDelegate {
    static let profileSharingNotice = "Arbetsytor som använder samma Edge-profil delar inloggningar, cookies, historik och tillägg. Före öppning kontrollerar Reprise bara att profilmappen finns, inte vad den innehåller eller om det är rätt profil. Nya Edge-fönster kopplas inte automatiskt, så koppla dem själv med Koppla eller lossa fönster. Projektets separata Edge-profil påverkas inte."

    /// Tests must assign a controller with a temporary store and a synthetic launcher.
    var profileController: ProfileController {
        get {
            if let known = objc_getAssociatedObject(self, &profileControllerKey) as? ProfileController { return known }
            let directory = URL.applicationSupportDirectory.appendingPathComponent("Reprise", isDirectory: true)
            let created = ProfileController(store: ProfileStore(directory: directory), launcher: .live)
            self.profileController = created
            return created
        }
        set { objc_setAssociatedObject(self, &profileControllerKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    func addProfileMenu(to menu: NSMenu) {
        let section = submenu("Befintlig Edge-profil", in: menu)
        let workspace = desktop.active
        let ready = !opening && !modal
        guard let book = try? profileController.load() else {
            add("Profilkopplingarna kunde inte läsas", to: section) { _ in }.isEnabled = false
            return
        }
        let linked = book.profile(for: workspace.id)
        add(linked.map { "Kopplad · \($0.label) (\($0.directory.name))" } ?? "Ingen profil kopplad",
            to: section) { _ in }.isEnabled = false
        let overview = submenu("Profiler per arbetsyta", in: section)
        for project in desktop.book.projects {
            add("\(project.name): \(book.profile(for: project.id)?.label ?? "Ingen profil")",
                to: overview) { _ in }.isEnabled = false
        }
        section.addItem(.separator())

        let open = add("Öppna nytt Edge-fönster", to: section) { owner in
            guard let linked else { throw ProfileBook.Failure.missing }
            try owner.openProfile(linked, expected: book)
        }
        open.isEnabled = ready && linked != nil
        open.toolTip = "Öppnar alltid ett nytt fönster, även om Edge redan är igång. Koppla fönstret själv efteråt."

        let reopens = book.reopens(workspace.id)
        let reopen = add("Öppna vid byte hit om Edge är stängt", to: section) { owner in
            if !reopens {
                guard owner.prompt("Öppna Edge vid byte till \(workspace.name)?",
                                   message: "När du själv byter till arbetsytan öppnas ett nytt fönster i profilen, men bara om Edge är helt stängt. Även projektens separata Edge-fönster räknas som öppna.\n\n" + Self.profileSharingNotice,
                                   button: "Aktivera", cancel: true) != nil else { return }
            }
            try owner.editProfiles(book, workspace: workspace.id) { try $0.setReopen(!reopens, for: workspace.id) }
            owner.inform(reopens ? "Edge öppnas inte längre vid byte." : "Edge öppnas vid byte hit om Edge är stängt.")
        }
        reopen.state = reopens ? .on : .off
        reopen.isEnabled = ready && linked != nil

        let choices = submenu("Välj sparad profil", in: section)
        if book.profiles.isEmpty { add("Inga sparade profiler", to: choices) { _ in }.isEnabled = false }
        for profile in book.profiles {
            let row = add("\(profile.label) (\(profile.directory.name))", to: choices) { owner in
                guard owner.prompt("Använd \(profile.label) för \(workspace.name)?",
                                   message: Self.profileSharingNotice,
                                   button: "Använd", cancel: true) != nil else { return }
                try owner.editProfiles(book, workspace: workspace.id) { try $0.link(workspace.id, to: profile.id) }
                owner.inform("Profilen \(profile.label) används för \(workspace.name).")
            }
            row.state = profile.id == linked?.id ? .on : .off
            row.isEnabled = ready && profile.id != linked?.id
        }

        // The profile directories are listed only after this item is chosen, never while building the menu.
        let pick = add("Välj bland profiler på datorn…", to: section) { try $0.pickProfile(book, workspace: workspace) }
        pick.isEnabled = ready
        pick.toolTip = "Visar namnen på Edges profilmappar när du väljer det här. Reprise läser inte vad de innehåller."
        add("Lägg till profil…", to: section) { try $0.addProfile(book, workspace: workspace) }
            .isEnabled = ready && book.profiles.count < ProfileBook.maximumProfiles
        add("Koppla bort profilen", to: section) { owner in
            try owner.editProfiles(book, workspace: workspace.id) { $0.unlink(workspace.id) }
            owner.inform("Profilen är bortkopplad från \(workspace.name). Öppna fönster lämnas orörda.")
        }.isEnabled = ready && linked != nil

        guard !book.profiles.isEmpty else { return }
        let forget = submenu("Glöm sparad profil", in: section)
        for profile in book.profiles {
            add("\(profile.label) (\(profile.directory.name))…", to: forget) { owner in
                let count = book.linkCount(profile.id)
                guard owner.prompt("Glöm \(profile.label)?",
                                   message: "Reprise tar bort namnet och \(count) \(count == 1 ? "koppling" : "kopplingar") till arbetsytor. Profilen och dess data i Edge påverkas inte.",
                                   button: "Glöm", cancel: true, destructive: true) != nil else { return }
                try owner.editProfiles(book, workspace: workspace.id) { try $0.remove(profile.id) }
                owner.inform("Profilen är borttagen från Reprise.")
            }.isEnabled = ready
        }
    }

    /// Call only after a completed switch that the user started.
    func reopenProfileIfNeeded() {
        guard desktop != nil else { return }
        profileController.cancel()
        let book: ProfileBook
        do { book = try profileController.load() }
        catch {
            inform("Profilkopplingarna kunde inte läsas. Edge öppnades inte.")
            return
        }
        let workspace = desktop.active.id
        guard book.reopens(workspace), let profile = book.profile(for: workspace) else { return }
        // An unfinished opening may be about to start an isolated Edge.
        guard !opening else {
            inform("Edge-profilen öppnades inte, eftersom en annan öppning pågår.")
            return
        }
        profileController.launch(profile.directory, mode: .onlyIfAbsent,
                                 stillCurrent: profileScope(workspace)) { [weak self] result in
            switch result {
            case .success(.requested): self?.informProfileRequested(profile)
            case .success(.alreadyRunning): break
            case .failure(let error): self?.inform(error.localizedDescription)
            }
        }
    }

    private func openProfile(_ profile: ProfileBook.Profile, expected book: ProfileBook) throws {
        guard !opening, !modal else { throw Desktop.Problem.changed }
        guard try profileController.load() == book else { throw ProfileStore.Failure.changed }
        profileController.launch(profile.directory, mode: .explicit,
                                 stillCurrent: profileScope(desktop.active.id)) { [weak self] result in
            switch result {
            case .success: self?.informProfileRequested(profile)
            case .failure(let error): self?.perform { throw error }
            }
        }
    }

    private func informProfileRequested(_ profile: ProfileBook.Profile) {
        inform("Edge ombads öppna \(profile.label). Koppla fönstret själv.")
    }

    private func profileScope(_ workspace: UUID) -> @MainActor () -> Bool {
        let visit = desktop.visit
        return { [weak self] in
            guard let self else { return false }
            return !self.opening && self.desktop.visit == visit && self.desktop.active.id == workspace
        }
    }

    func editProfiles(_ expected: ProfileBook, workspace: UUID,
                      _ change: (inout ProfileBook) throws -> Void) throws {
        guard !opening, !modal, desktop.active.id == workspace else { throw Desktop.Problem.changed }
        try profileController.edit(expected, change)
    }

    private func addProfile(_ book: ProfileBook, workspace: ProjectBook.Project) throws {
        try withDialogSequence {
            guard let input = prompt("Lägg till en befintlig Edge-profil",
                                     message: "Välj ett eget namn för profilen, till exempel Arbete. Namnet sparas bara i Reprise.",
                                     initial: "", button: "Fortsätt", cancel: true) else { return }
            let label = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard book.acceptsLabel(label) else { throw ProfileBook.Failure.label }
            guard let name = prompt("Ange profilmappen för \(label)",
                                    message: Self.profileDirectoryHelp + " Ange bara mappnamnet. Namnet kontrolleras inte när du sparar. Om mappen saknas när profilen ska öppnas startar Reprise inte Edge. Ett felaktigt nummer kan fortfarande öppna en annan befintlig profil.\n\n" + Self.profileSharingNotice,
                                    initial: "", button: "Spara och koppla", cancel: true) else { return }
            try editProfiles(book, workspace: workspace.id) {
                let profile = try $0.add(label: label, directory: name)
                try $0.link(workspace.id, to: profile.id)
            }
            inform("Profilen \(label) används för \(workspace.name).")
        }
    }
}
