import AppKit
import RepriseCore
import RepriseMac

/// One existing profile directory, described only by its name and what the user saved in Reprise.
struct ProfileChoice: Equatable {
    let directory: ProfileDirectory
    let saved: ProfileBook.Profile?
    /// Names of current workspaces that already use the saved profile.
    let workspaces: [String]
    let isCurrent: Bool

    var title: String {
        guard let saved else { return "\(directory.name) · Inte sparad" }
        let title = "\(directory.name) · \(saved.label)"
        if isCurrent { return title + " · Används här" }
        switch workspaces.count {
        case 0: return title
        case 1: return title + " · 1 arbetsyta"
        default: return title + " · \(workspaces.count) arbetsytor"
        }
    }

    static func choices(_ found: [ProfileDirectory], book: ProfileBook,
                        workspaces: [(id: UUID, name: String)], active: UUID) -> [Self] {
        found.map { directory in
            let saved = book.profiles.first { $0.directory == directory }
            let users = workspaces.filter { saved != nil && book.profile(for: $0.id) == saved }
            return Self(directory: directory, saved: saved, workspaces: users.map(\.name),
                        isCurrent: users.contains { $0.id == active })
        }
    }
}

extension AppDelegate {
    static let profileDirectoryHelp = "Så hittar du rätt mapp: öppna Edge med profilen, skriv edge://version i adressfältet och läs raden med profilsökvägen. Det sista ledet är mappnamnet, till exempel Default eller Profile 2."

    /// Scans once, after the user has chosen the menu item. Nothing is saved before the last approval.
    func pickProfile(_ book: ProfileBook, workspace: ProjectBook.Project) throws {
        try withDialogSequence {
            guard let found = try readingEdgeFolder({ try ProfilePicker.scan() }) else { return }
            guard !found.isEmpty else { throw ProfilePicker.Failure.empty }
            let choices = ProfileChoice.choices(found, book: book,
                                                workspaces: desktop.book.projects.map { (id: $0.id, name: $0.name) },
                                                active: workspace.id)
            guard let choice = chooseProfile(choices, workspace: workspace.name) else { return }

            if let saved = choice.saved {
                let users = choice.workspaces.isEmpty ? "" : "Används redan av \(choice.workspaces.joined(separator: ", ")).\n\n"
                guard prompt("Använd \(saved.label) för \(workspace.name)?",
                             message: users + Self.profileSharingNotice,
                             button: "Använd", cancel: true) != nil else { return }
                try ProfilePicker.confirm(choice.directory)
                try editProfiles(book, workspace: workspace.id) { try $0.link(workspace.id, to: saved.id) }
                inform("Profilen \(saved.label) används för \(workspace.name).")
                return
            }

            guard book.profiles.count < ProfileBook.maximumProfiles else { throw ProfileBook.Failure.full }
            guard let input = prompt("Namnge \(choice.directory.name)",
                                     message: "Välj ett eget namn för profilen, till exempel Arbete. Namnet sparas bara i Reprise.\n\n" + Self.profileSharingNotice,
                                     initial: "", button: "Spara och koppla", cancel: true) else { return }
            let label = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard book.acceptsLabel(label) else { throw ProfileBook.Failure.label }
            try ProfilePicker.confirm(choice.directory)
            try editProfiles(book, workspace: workspace.id) {
                let profile = try $0.add(label: label, directory: choice.directory.name)
                try $0.link(workspace.id, to: profile.id)
            }
            inform("Profilen \(label) används för \(workspace.name).")
        }
    }

    /// Returns only an explicit selection. No directory is preselected.
    private func chooseProfile(_ choices: [ProfileChoice], workspace: String) -> ProfileChoice? {
        guard !modal else { return nil }
        let alert = NSAlert()
        alert.messageText = "Vilken Edge-profil ska \(workspace) använda?"
        alert.informativeText = "Listan visar bara mappnamn och namn som du har sparat i Reprise. Reprise läser inte vad mapparna innehåller och vet inte vilket konto de hör till.\n\n" + Self.profileDirectoryHelp
        let approve = alert.addButton(withTitle: "Fortsätt")
        alert.addButton(withTitle: "Avbryt").keyEquivalent = "\u{1b}"

        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.autoenablesItems = false
        let placeholder = NSMenuItem(title: "Välj profilmapp", action: nil, keyEquivalent: "")
        placeholder.tag = -1
        placeholder.isEnabled = false
        popup.menu?.addItem(placeholder)
        for (index, choice) in choices.enumerated() {
            let item = NSMenuItem(title: choice.title, action: nil, keyEquivalent: "")
            item.tag = index
            item.isEnabled = !choice.isCurrent
            popup.menu?.addItem(item)
        }
        popup.select(placeholder)
        popup.lineBreakMode = .byTruncatingTail
        popup.setAccessibilityLabel("Profilmapp")
        popup.sizeToFit()
        popup.setFrameSize(NSSize(width: min(max(popup.frame.width, 290), 480), height: popup.frame.height))
        alert.accessoryView = popup

        let approval = RecallApproval(button: approve)
        popup.target = approval
        popup.action = #selector(RecallApproval.selectionChanged(_:))
        alert.layout()
        alert.window.initialFirstResponder = popup

        return withDialog { () -> ProfileChoice? in
            RunLoop.main.perform(inModes: [.modalPanel]) { [weak alert, weak popup] in
                MainActor.assumeIsolated {
                    guard let alert, let popup, NSApp.modalWindow === alert.window else { return }
                    alert.window.makeKey()
                    alert.window.makeFirstResponder(popup)
                }
            }
            // Control targets are weak, so keep the approval gate alive for the whole session.
            let response = withExtendedLifetime(approval) { alert.runModal() }
            guard response == .alertFirstButtonReturn, approve.isEnabled,
                  let index = popup.selectedItem?.tag, choices.indices.contains(index) else { return nil }
            return choices[index]
        }
    }
}
