import AppKit
import RepriseCore
import RepriseMac

extension AppDelegate {
    func withDialog<T>(_ body: () -> T?) -> T? {
        guard !modal else { return nil }
        drag.cancel()
        dial.cancel()
        palette.cancel()
        let prior = NSWorkspace.shared.frontmostApplication
        modal = true
        defer {
            modal = false
            if NSRunningApplication.current.isActive, prior != .current {
                prior?.activate(from: .current, options: [])
            }
        }
        NSApp.activate()
        return body()
    }

    func copyConfiguration() throws {
        let text = try ConfigurationReview.prompt(desktop.book, revision: desktop.revision)
        guard prompt("Kopiera underlag till urklipp?",
                     message: "Underlaget visar arbetsytornas namn, ID:n, grundlayouter, inställningar och om de har resurser. Adresser, sökvägar och historik utelämnas. Urklippshistorik och andra enheter kan spara texten. Dela den bara med en AI som du litar på.",
                     button: "Kopiera", cancel: true, document: text) != nil else { return }
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(text, forType: .string) else { throw Desktop.Problem.clipboard }
        inform("Kopierat · Lägg till din fråga hos din AI")
    }

    func reviewConfiguration() throws {
        guard !opening, let input = prompt("Granska AI-förslag",
                    message: "Klistra in enbart JSON från din AI. Nästa steg visar vad som skulle ändras.",
                    button: "Förhandsvisa", cancel: true, document: "", editable: true) else { return }
        guard input.utf8.count <= ConfigurationSchema.maxBytes else { throw Desktop.Problem.invalidProposal }
        let plan = try desktop.previewConfiguration(Data(input.utf8))
        guard prompt("Tillämpa ändringarna?",
                     message: "Fönster och Edge-profiler lämnas orörda. Du kan ångra innan nästa ändring, byte eller avslut. Avstängd inlärning och raderad historik återställs inte.",
                     button: "Tillämpa", cancel: true,
                     document: ConfigurationReview.summary(plan)) != nil else { return }
        guard !opening else { throw Desktop.Problem.changed }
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
