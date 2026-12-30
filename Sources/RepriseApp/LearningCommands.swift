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

    /// Shown only when there is a suggestion. Consent and history are in the settings.
    func addLearningSuggestion(to menu: NSMenu, display: NSScreen?) {
        guard !opening, let desktop, let display, let suggestion = desktop.suggestion(on: display) else { return }
        let scope = LearningContext(self)
        let section = submenu("Layoutförslag · " + suggestion.layout.name, in: menu)
        add("Granska förslaget…", to: section) {
            try $0.approveLearning(suggestion, on: display, scope: scope)
        }
        add("Avvisa förslaget", to: section) { owner in
            try scope.validate(owner)
            try owner.desktop.resolve(suggestion, on: display, accept: false)
            owner.inform("Förslaget har avvisats. Layouten är oförändrad.", .done)
        }
    }

    func setLearning(_ enable: Bool) throws {
        let scope = LearningContext(self)
        try scope.validate(self)
        guard desktop.active.options.learning != enable else { return }
        let detail = enable ? "Reprise sparar lokalt hur du manuellt fördelar kopplade fönster över skärmen. Efter tre liknande besök kan du välja ett förslag i menyn. Inga titlar eller dokument sparas för inlärning."
            : "All inlärningshistorik för arbetsytan raderas. Sparade layouter finns kvar."
        guard prompt(enable ? "Lär av arbetsytan?" : "Avsluta inlärning?",
                     message: detail, button: enable ? "Aktivera" : "Stäng av och radera",
                     cancel: true, destructive: !enable) != nil else { return }
        try scope.validate(self)
        try desktop.configure(scope.project) { $0.learning = enable }
    }

    func reviewLearning(_ entry: ZoneLearning.Entry, number: Int, display: UUID?) throws {
        let scope = LearningContext(self)
        try scope.validate(self)
        let alert = LearningReview.alert(entry, number: number, display: display, project: desktop.active.name)
        guard withDialog({ alert.runModal() == .alertSecondButtonReturn }) == true else { return }
        try scope.forget(entry, in: self)
        inform("Grupp \(number) har raderats. Sparade layouter finns kvar.", .done)
    }

    func clearLearning() throws {
        let scope = LearningContext(self)
        try scope.validate(self)
        guard prompt("Radera arbetsytans inlärningshistorik?",
                     message: "Alla grupper raderas. Det går inte att ångra. Sparade layouter finns kvar.",
                     button: "Radera", cancel: true, destructive: true) != nil else { return }
        try scope.validate(self)
        try desktop.configure(scope.project) { $0.history = .empty }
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
        inform("Skärmens layout · " + suggestion.layout.name, .done)
    }
}
