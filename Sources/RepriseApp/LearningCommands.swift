import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    /// Carry no window handles or private resources through a local consent dialog.
    @MainActor
    struct LearningContext {
        let project: UUID
        let revision: Int64
        let visit: UUID
        let generation: UInt64

        init(_ owner: AppDelegate) {
            project = owner.desktop.active.id
            revision = owner.desktop.revision
            visit = owner.desktop.visit
            generation = owner.displayGeneration
        }

        func validate(_ owner: AppDelegate) throws {
            guard !owner.opening, !owner.modal, owner.desktop.active.id == project,
                  owner.desktop.revision == revision, owner.desktop.visit == visit,
                  owner.displayGeneration == generation else { throw Desktop.Problem.changed }
            try owner.desktop.confirmCatalogue()
        }

        func forget(_ entry: ZoneLearning.Entry, in owner: AppDelegate) throws {
            try validate(owner)
            try owner.desktop.configure(project) { options in
                guard options.learning, options.history.forget(entry) else { throw Desktop.Problem.changed }
            }
        }
    }

    func addLearning(to menu: NSMenu, display: NSScreen?) {
        let scope = LearningContext(self)
        let section = submenu("Layoutförslag", in: menu)
        let enabled = desktop.active.options.learning
        let consent = add("Lär av mina justeringar", to: section) { owner in
            try scope.validate(owner)
            let detail = enabled ? "All inlärningshistorik för arbetsytan raderas. Sparade layouter finns kvar."
                : "Reprise sparar lokalt hur du manuellt fördelar kopplade fönster över skärmen. Efter tre liknande besök kan du välja ett förslag i menyn. Inga titlar eller dokument sparas för inlärning."
            guard owner.prompt(enabled ? "Avsluta inlärning?" : "Lär av arbetsytan?",
                               message: detail, button: enabled ? "Stäng av och radera" : "Aktivera",
                               cancel: true, destructive: enabled) != nil else { return }
            try scope.validate(owner)
            try owner.desktop.configure(scope.project) { $0.learning = !enabled }
        }
        consent.state = enabled ? .on : .off
        consent.isEnabled = !opening
        guard enabled else { return }

        if !opening, let display, let suggestion = desktop.suggestion(on: display) {
            add("Granska förslag · " + suggestion.layout.name + "…", to: section) {
                try $0.approveLearning(suggestion, on: display, scope: scope)
            }
            add("Avvisa förslaget", to: section) { owner in
                try scope.validate(owner)
                try owner.desktop.resolve(suggestion, on: display, accept: false)
                owner.inform("Förslaget har avvisats. Layouten är oförändrad.")
            }
        } else {
            add(opening ? "Öppning pågår" : "Inget nytt förslag", to: section) { _ in }.isEnabled = false
        }

        let entries = desktop.active.options.history.entries
        let list = submenu("Granska historik", in: section)
        let displayID = display?.repriseKey.flatMap(UUID.init(uuidString:))
        if entries.isEmpty {
            add("Inga manuella justeringar sparade", to: list) { _ in }.isEnabled = false
        }
        for (index, entry) in entries.enumerated() {
            let number = index + 1
            let title = LearningReview.title(entry, number: number, display: displayID)
            add(title + "…", to: list) { owner in
                try scope.validate(owner)
                let alert = LearningReview.alert(entry, number: number, display: displayID,
                                                 project: owner.desktop.active.name)
                guard owner.withDialog({ alert.runModal() == .alertSecondButtonReturn }) == true else { return }
                try scope.forget(entry, in: owner)
                owner.inform("Grupp \(number) har raderats. Sparade layouter finns kvar.")
            }.isEnabled = !opening
        }
        add("Radera all historik…", to: section) { owner in
            try scope.validate(owner)
            guard owner.prompt("Radera arbetsytans inlärningshistorik?",
                               message: "Alla grupper raderas. Det går inte att ångra. Sparade layouter finns kvar.",
                               button: "Radera", cancel: true, destructive: true) != nil else { return }
            try scope.validate(owner)
            try owner.desktop.configure(scope.project) { $0.history = .empty }
        }.isEnabled = !entries.isEmpty && !opening
    }

    private func approveLearning(_ suggestion: Desktop.Suggestion, on display: NSScreen,
                                 scope: LearningContext) throws {
        try scope.validate(self)
        let project = desktop.active
        let key = suggestion.display.uuidString
        guard NSScreen.screens.contains(display), display.repriseKey == key,
              desktop.suggestion(on: display) == suggestion,
              let entry = project.options.history.entries.first(where: {
                  $0.matches(display: suggestion.display, roles: suggestion.roles)
              }), entry.suggested == suggestion.layout.widths else { throw Desktop.Problem.changed }
        try checkDisplayCapacity(for: key)
        let area = display.visibleFrame
        let alert = LearnedLayoutReview.alert(
            project: project.name, display: display.localizedName, previous: project.template(for: key),
            replacement: suggestion.layout, overridesDisplay: project.options.byDisplay[key] != nil,
            widths: entry.widths, area: area.size)
        guard withDialog({ alert.runModal() == .alertFirstButtonReturn }) == true else { return }
        try scope.validate(self)
        guard NSScreen.screens.contains(display), display.visibleFrame == area,
              display.repriseKey == key else { throw Desktop.Problem.changed }
        try desktop.resolve(suggestion, on: display, accept: true)
        inform("Skärmens layout · " + suggestion.layout.name)
    }
}
