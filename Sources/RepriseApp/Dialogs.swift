import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    /// Keep a single focus owner across a sequence of local decisions.
    func withDialogSequence<T>(_ body: () throws -> T) rethrows -> T {
        guard !reviewingDialogs else { return try body() }
        let prior = NSWorkspace.shared.frontmostApplication
        reviewingDialogs = true
        defer {
            reviewingDialogs = false
            if NSRunningApplication.current.isActive, prior != .current {
                prior?.activate(from: .current, options: [])
            }
        }
        return try body()
    }

    func withDialog<T>(_ body: () -> T?) -> T? {
        guard !modal else { return nil }
        return withDialogSequence {
            zonePicker.cancel()
            drag.cancel()
            dial.cancel()
            palette.cancel()
            modal = true
            defer { modal = false }
            NSApp.activate()
            return body()
        }
    }

    enum ConfigurationScope { case active, all }

    func copyConfiguration(_ scope: ConfigurationScope) throws {
        let revision = desktop.revision
        let visit = desktop.visit
        let text = try scope == .active
            ? ConfigurationReview.activePrompt(desktop.book, revision: revision)
            : ConfigurationReview.prompt(desktop.book, revision: revision)
        let title = scope == .active ? "Kopiera underlag för \(desktop.active.name)?" : "Kopiera underlag för alla arbetsytor?"
        let contents = scope == .active
            ? "Underlaget visar bara den aktiva arbetsytans namn, ID, inställningar, antal layouter och om det finns resurser."
            : "Underlaget visar namn, ID, inställningar, antal layouter och om det finns resurser för alla arbetsytor."
        guard prompt(title,
                     message: contents + " Adresser, sökvägar och historik utelämnas. Urklippshistorik och andra enheter kan spara texten. Dela den bara med en AI som du litar på.",
                     button: "Kopiera", cancel: true, document: text) != nil else { return }
        guard desktop.visit == visit, desktop.revision == revision else { throw Desktop.Problem.changed }
        try desktop.confirmCatalogue()
        try copyApprovedText(text)
        inform("Kopierat · Lägg till din fråga hos din AI", .done)
    }

    func copyApprovedText(_ text: String) throws {
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(text, forType: .string) else { throw Desktop.Problem.clipboard }
    }

    func undoConfigurationChange() throws {
        guard !opening else { throw Desktop.Problem.changed }
        let revision = desktop.revision
        let summary = try ConfigurationReview.summary(from: desktop.book, to: desktop.previewUndo())
        guard prompt("Ångra den senaste inställningsändringen?", message: "Fönster och Edge-profiler lämnas orörda.",
                     button: "Ångra", cancel: true, document: summary) != nil else { return }
        try desktop.undoConfiguration(expected: revision)
        inform("Inställningarna har återställts.", .done)
    }

    func reviewConfiguration(_ scope: ConfigurationScope, display: ConfigurationDisplay?) throws {
        try withDialogSequence { try reviewProposal(scope, display: display) }
    }

    private func reviewProposal(_ scope: ConfigurationScope, display: ConfigurationDisplay?) throws {
        let project = scope == .active ? desktop.active.id : nil
        let revision = desktop.revision
        let visit = desktop.visit
        let title = scope == .active ? "Granska förslag för \(desktop.active.name)" : "Granska förslag för alla arbetsytor"
        let limits = scope == .active ? "Förslaget får bara ändra den aktiva arbetsytan."
            : "Förslaget kan ändra flera arbetsytor, skapa nya och ta bort befintliga."
        let destination = display.map {
            "I förslaget betyder ”current” skärmen \(ConfigurationReview.quotedName($0.name))."
        } ?? "Ingen skärm har identifierats. Värdet ”current” kan inte användas."
        var draft = ""
        // Layout requests need the captured display, so they are only offered when it exists.
        var hint = scope == .active && display != nil
            ? "Skriv 26/37/37 för arbetsytans standard, ”Spara layout här 26/37/37” för skärmen eller ”Spara mall 26/37/37 som Skrivrum” för senare bruk. Du kan också klistra in ett JSON-förslag eller ett oförändrat layoutresultat från Reprise."
            : "Klistra in enbart JSON. Nästa steg visar vad som skulle ändras."
        let proposal: Desktop.EditorProposal
        review: while true {
            guard !opening, let input = prompt(title, message: [limits, destination, hint].joined(separator: "\n"),
                        button: "Förhandsvisa", cancel: true, document: draft, editable: true) else { return }
            let entry = ConfigurationEntry.classify(input, activeOnly: scope == .active && display != nil)
            guard !opening, desktop.revision == revision, desktop.visit == visit else { throw Desktop.Problem.changed }
            switch entry {
            case .invalidProposal:
                throw Desktop.Problem.invalidProposal
            case .invalidLayout:
                draft = input
                hint = "Inget har sparats. Ange 2 till 6 kolumner på minst 10 % var, totalt 100 %. Prova 26/37/37 eller ”Spara layout här 26/37/37”."
            case .layout(let request):
                // Resolve only the display captured before review, never the pointer or main screen.
                guard let display else { throw Desktop.Problem.displayChanged }
                let screen = try display.verifiedScreen(generation: displayGeneration)
                try previewLayout(request, on: screen, expected: revision)
                return
            case .proposal(let data):
                do {
                    proposal = try desktop.previewEditorInput(data, only: project, display: display)
                    break review
                } catch Desktop.Problem.invalidProposal {
                    draft = input
                    hint = "Inget har sparats. Kontrollera JSON, arbetsytans ID och att förslaget gör en tillåten ändring. Ta bort eventuella kodblock."
                    if scope == .active, display != nil {
                        hint += " Ett helt layoutresultat måste stämma med skärmens mått och arbetsytans revision."
                    }
                }
            }
        }
        try proposal.reviewDisplay?.verify(generation: displayGeneration)
        var details = ConfigurationReview.summary(proposal.plan)
        var diagram: LayoutDiagram?
        if let display = proposal.reviewDisplay, let geometry = proposal.geometry {
            details = geometry.summary + "\n\n" + details
            if let template = geometry.diagram {
                guard !template.frames(in: display.area).isEmpty else { throw Desktop.Problem.displayChanged }
                diagram = LayoutDiagram(template: template, width: display.area.width,
                                        height: display.area.height, compact: true)
            }
        }
        guard prompt("Tillämpa ändringarna?",
                     message: "Fönster och Edge-profiler lämnas orörda. Du kan ångra innan nästa ändring, byte eller avslut. Avstängd inlärning och raderad historik återställs inte.",
                     button: "Tillämpa", cancel: true,
                     document: details, diagram: diagram) != nil else { return }
        guard !opening, desktop.revision == revision, desktop.visit == visit else { throw Desktop.Problem.changed }
        try proposal.reviewDisplay?.verify(generation: displayGeneration)
        try desktop.confirmCatalogue()
        try desktop.applyConfiguration(proposal.plan, verifiedDisplay: proposal.reviewDisplay?.id)
        inform("Inställningarna har sparats", .done)
    }

    func editMenu() {
        let bar = NSMenu()
        let edit = submenu("Redigera", in: bar)
        edit.autoenablesItems = true
        for (label, selector, key) in [("Klipp ut", "cut:", "x"), ("Kopiera", "copy:", "c"),
                                       ("Klistra in", "paste:", "v"), ("Markera allt", "selectAll:", "a")] {
            edit.addItem(withTitle: label, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        NSApp.mainMenu = bar
    }

    static func documentPreview(_ document: String, title: String, editable: Bool = false) -> NSScrollView? {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 440, height: 236)
        guard let view = scroll.documentView as? NSTextView else { return nil }
        view.isRichText = false
        view.importsGraphics = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isEditable = editable
        view.isSelectable = true
        view.font = editable ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 14)
        view.textContainerInset = NSSize(width: 8, height: 8)
        view.string = document
        view.setAccessibilityLabel(title)
        scroll.hasVerticalScroller = true
        return scroll
    }

    /// Stacks choices top down below the optional diagram and document.
    static func optionAccessory(preview: NSView?, options: [NSButton], option: NSButton? = nil,
                                diagram: LayoutDiagram? = nil) -> NSView? {
        let choices = options + (option.map { [$0] } ?? [])
        guard !choices.isEmpty || diagram != nil else { return preview }
        choices.forEach { $0.sizeToFit() }
        if preview == nil, diagram == nil, choices.count == 1 { return choices[0] }

        let spacing: CGFloat = 6
        let previewGap: CGFloat = 10
        let choiceWidth = choices.map { $0.frame.width.rounded(.up) }.max() ?? 0
        let width = max(preview?.frame.width ?? 0, diagram?.frame.width ?? 0, choiceWidth)

        if let scroll = preview as? NSScrollView {
            // Keep all choices visible by reducing the scrollable preview.
            let extra = choices.dropFirst().reduce(CGFloat(0)) { $0 + $1.frame.height + spacing }
            let current = scroll.frame.height
            let header = diagram.map { $0.frame.height + previewGap } ?? 0
            let height = max(min(120, current), current - extra - header)
            scroll.setFrameSize(NSSize(width: width, height: height))
        }

        // AppKit coordinates start at the bottom, so the last choice is placed first.
        var top: CGFloat = 0
        for (index, choice) in choices.reversed().enumerated() {
            if index > 0 { top += spacing }
            choice.setFrameOrigin(NSPoint(x: 0, y: top))
            top += choice.frame.height
        }
        if let preview {
            if top > 0 { top += previewGap }
            preview.setFrameOrigin(NSPoint(x: 0, y: top))
            top += preview.frame.height
        }

        if let diagram {
            if top > 0 { top += previewGap }
            diagram.setFrameOrigin(NSPoint(x: (width - diagram.frame.width) / 2, y: top))
            top += diagram.frame.height
        }

        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: top))
        if let diagram { container.addSubview(diagram) }
        if let preview { container.addSubview(preview) }
        choices.forEach { container.addSubview($0) }
        return container
    }

    /// A question with several answers. The first is the default, and Escape gives the one at `escape`. Returns
    /// the position of the answer, or nothing when none was given: another dialog was open, or this one was
    /// ended from outside.
    func choose(_ title: String, message: String, buttons: [String], escape: Int? = nil) -> Int? {
        guard !modal, !buttons.isEmpty else { return nil }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        for (index, label) in buttons.enumerated() {
            let button = alert.addButton(withTitle: label)
            if index == escape { button.keyEquivalent = "\u{1b}" }
        }
        return withDialog {
            let answer = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            return buttons.indices.contains(answer) ? answer : nil
        }
    }

    func prompt(_ title: String, message: String, initial: String? = nil, button: String,
                        cancel: Bool = false, document: String? = nil, editable: Bool = false,
                        destructive: Bool = false, option: NSButton? = nil, diagram: LayoutDiagram? = nil) -> String? {
        guard !modal else { return nil }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let primary = alert.addButton(withTitle: button)
        if cancel { alert.addButton(withTitle: "Avbryt").keyEquivalent = "\u{1b}" }
        if destructive {
            primary.hasDestructiveAction = true
            primary.keyEquivalent = ""
            alert.window.defaultButtonCell = nil
        }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 25))
        var preview: NSView?
        if let initial {
            field.stringValue = initial
            preview = field
        }
        var text: NSTextView?
        if let document {
            guard let scroll = Self.documentPreview(document, title: title, editable: editable),
                  let view = scroll.documentView as? NSTextView else { return nil }
            preview = scroll
            text = view
        }
        alert.accessoryView = Self.optionAccessory(preview: preview, options: [], option: option, diagram: diagram)
        if let text {
            alert.window.initialFirstResponder = text
            // A pasted return or an accidental keystroke must never approve an edit or export.
            alert.window.defaultButtonCell = nil
            alert.buttons.first?.keyEquivalent = ""
        } else if initial != nil {
            alert.window.initialFirstResponder = field
        }
        return withDialog {
            if initial != nil || editable {
                alert.layout()
                let input: NSView = text ?? field
                RunLoop.main.perform(inModes: [.modalPanel]) { [weak input, weak alert] in
                    MainActor.assumeIsolated {
                        guard let input, let alert, NSApp.modalWindow === alert.window else { return }
                        alert.window.makeKey()
                        if alert.window.makeFirstResponder(input), let field = input as? NSTextField {
                            field.selectText(nil)
                        }
                    }
                }
            }
            let result = alert.runModal()
            guard result == .alertFirstButtonReturn else { return nil }
            return text?.string ?? field.stringValue
        }
    }
}

/// What the start says when the list of workspaces cannot be opened, one text for each cause.
enum StartFailure {
    enum Choice: Equatable { case show, startOver, retry, quit }

    static let title = "Listan över arbetsytor kunde inte öppnas"

    static func message(_ problem: ProjectStore.StartProblem) -> String {
        let cause: String
        switch problem {
        case .busy:
            cause = "Ett annat program använder mappen just nu, troligen en annan kopia av Reprise. Stäng den och starta Reprise igen."
        case .folder:
            cause = "Mappen Reprise i Bibliotek/Application Support, eller en mapp ovanför den, är inte privat för ditt konto. "
                + "Den kan saknas, ha en annan ägare, vara skrivbar för andra eller vara en länk. Rätta mappen och starta Reprise igen."
        case .sidecar:
            cause = "Bredvid listan ligger filer som Reprise inte har skapat. Deras namn börjar med reprise.sqlite följt av ett "
                + "bindestreck. Reprise öppnar inte listan så länge de ligger kvar."
        case .journal:
            cause = "En sparning avbröts, och journalfilen som ska återställa listan går inte att använda. Utan den kan listan "
                + "vara halvskriven, så Reprise öppnar den inte. Behåll reprise.sqlite och reprise.sqlite-journal tillsammans."
        case .database:
            cause = "Filen reprise.sqlite är inte en vanlig privat fil. Den kan vara tom, för stor, en länk eller läsbar för andra."
        case .content:
            cause = "Filen reprise.sqlite går inte att läsa som Reprises lista. Den kan vara skadad eller komma från ett annat program."
        case .newer:
            cause = "Listan är sparad av en nyare version av Reprise, och den här versionen kan inte läsa den. Starta den nyare "
                + "versionen, eller lägg tillbaka den lista som hör till den här."
        case .legacy:
            cause = "Den äldre listan projects.json kunde inte läsas, så Reprise har inte kunnat föra över den."
        case .unknown:
            cause = "Reprise hittar inget fel på filerna nu, så hindret kan ha varit tillfälligt. Välj Försök igen. Om det "
                + "händer igen, behåll hela mappen Reprise i Bibliotek/Application Support, också journalfiler."
        }
        let offer = ProjectStore.canStartOver(problem)
            ? " Börja om med ny lista flyttar den gamla listan till en egen mapp och raderar inget."
            : ""
        return cause + " Ingen annan lista har lästs in i stället." + offer
    }

    /// Starting over is offered only where moving the list aside can help. Where nothing is seen to be wrong the
    /// list may be whole, so another try is offered instead, and comes first.
    static func choices(_ problem: ProjectStore.StartProblem) -> [(label: String, choice: Choice)] {
        let all: [(label: String, choice: Choice)] = [("Försök igen", .retry), ("Visa mappen", .show),
                                                      ("Börja om med ny lista", .startOver), ("Avsluta", .quit)]
        return all.filter { item in
            switch item.choice {
            case .retry: problem == .unknown
            case .startOver: ProjectStore.canStartOver(problem)
            case .show, .quit: true
            }
        }
    }

    static let confirmTitle = "Börja om med en ny lista?"
    static let confirmMessage = "Den gamla listan och dess sparade kopplingar flyttas till en egen mapp i mappen Reprise, med "
        + "dagens datum och klockslag i namnet. Inget raderas. Reprise startar sedan med en ny lista med förvalda arbetsytor. "
        + "Övriga filer i mappen lämnas orörda. Du kan lägga tillbaka filerna för hand när Reprise är avslutat."
    static let confirmButton = "Börja om"

    static func moved(to folder: String) -> String { "Ny lista skapad. Den gamla ligger i mappen \(folder)." }

    /// The cause was gone when the move looked again, so the list stayed.
    static let keptTitle = "Listan över arbetsytor flyttades inte"
    static let keptMessage = "Reprise hittar inget fel på listan längre, så den ligger kvar orörd. Reprise försöker nu "
        + "starta med den."

    static let notMovedTitle = "Den gamla listan kunde inte flyttas"
    static let notMovedMessage = "Inget har raderats. Titta i mappen Reprise innan du försöker igen. Det som redan har "
        + "flyttats ligger i en mapp vars namn börjar med Undanlagd lista."
}
