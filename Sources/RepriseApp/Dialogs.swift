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
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(text, forType: .string) else { throw Desktop.Problem.clipboard }
        inform("Kopierat · Lägg till din fråga hos din AI")
    }

    func reviewConfiguration(_ scope: ConfigurationScope) throws {
        try withDialogSequence { try reviewProposal(scope) }
    }

    private func reviewProposal(_ scope: ConfigurationScope) throws {
        let project = scope == .active ? desktop.active.id : nil
        let revision = desktop.revision
        let visit = desktop.visit
        let title = scope == .active ? "Granska förslag för \(desktop.active.name)" : "Granska förslag för alla arbetsytor"
        let limits = scope == .active ? "Förslaget får bara ändra den aktiva arbetsytan."
            : "Förslaget kan ändra flera arbetsytor, skapa nya och ta bort befintliga."
        var draft = ""
        var hint = "Klistra in enbart JSON. Nästa steg visar vad som skulle ändras."
        let plan: ConfigurationProposal
        while true {
            guard !opening, let input = prompt(title, message: limits + " " + hint,
                        button: "Förhandsvisa", cancel: true, document: draft, editable: true) else { return }
            guard input.utf8.count <= ConfigurationSchema.maxBytes else { throw Desktop.Problem.invalidProposal }
            guard !opening, desktop.revision == revision, desktop.visit == visit else { throw Desktop.Problem.changed }
            do {
                plan = try desktop.previewConfiguration(Data(input.utf8), only: project)
                break
            } catch Desktop.Problem.invalidProposal {
                draft = input
                hint = "Inget har sparats. Kontrollera JSON, arbetsytans ID och att förslaget gör en tillåten ändring. Ta bort eventuella kodblock."
            }
        }
        guard prompt("Tillämpa ändringarna?",
                     message: "Fönster och Edge-profiler lämnas orörda. Du kan ångra innan nästa ändring, byte eller avslut. Avstängd inlärning och raderad historik återställs inte.",
                     button: "Tillämpa", cancel: true,
                     document: ConfigurationReview.summary(plan)) != nil else { return }
        guard !opening, desktop.revision == revision, desktop.visit == visit else { throw Desktop.Problem.changed }
        try desktop.applyConfiguration(plan)
        inform("Inställningarna har sparats")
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

    func prompt(_ title: String, message: String, initial: String? = nil, button: String,
                        cancel: Bool = false, document: String? = nil, editable: Bool = false,
                        destructive: Bool = false, alternative: String? = nil,
                        onAlternative: (() -> Void)? = nil, option: NSButton? = nil) -> String? {
        guard !modal else { return nil }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let primary = alert.addButton(withTitle: button)
        if cancel { alert.addButton(withTitle: "Avbryt").keyEquivalent = "\u{1b}" }
        if cancel, let alternative { alert.addButton(withTitle: alternative) }
        if destructive {
            primary.hasDestructiveAction = true
            primary.keyEquivalent = ""
            alert.window.defaultButtonCell = nil
        }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 25))
        if let initial {
            field.stringValue = initial
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
        }
        var text: NSTextView?
        if let document {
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
            alert.accessoryView = scroll
            alert.window.initialFirstResponder = view
            // A pasted return or an accidental keystroke must never approve an edit or export.
            alert.window.defaultButtonCell = nil
            alert.buttons.first?.keyEquivalent = ""
            text = view
        }
        if let option {
            if let preview = alert.accessoryView {
                let width = preview.frame.width
                let height = preview.frame.height
                option.sizeToFit()
                let offset = option.frame.height + 10
                let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height + offset))
                alert.accessoryView = nil
                preview.setFrameOrigin(NSPoint(x: 0, y: offset))
                container.addSubview(preview)
                container.addSubview(option)
                alert.accessoryView = container
            } else {
                option.sizeToFit()
                alert.accessoryView = option
            }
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
            if result == .alertThirdButtonReturn, let onAlternative, alternative != nil {
                onAlternative()
                return ""
            }
            guard result == .alertFirstButtonReturn else { return nil }
            return text?.string ?? field.stringValue
        }
    }
}
