import AppKit
import UniformTypeIdentifiers

/// The caller owns activation. Neither panel creates a file or writes a reference.
@MainActor
enum NewDocumentPanel {
    static func run(projectName: String) -> (file: URL, remember: Bool)? {
        guard let wordType = UTType(filenameExtension: "docx") else { return nil }
        let remember = option()
        let panel = NSSavePanel()
        panel.title = "Nytt Word-dokument i " + projectName
        panel.prompt = "Skapa och öppna"
        panel.message = "Välj ett nytt namn i en egen lokal mapp. Befintliga filer ersätts aldrig. "
            + "Reprise kopplar Word-fönstret till arbetsytan. Kryssa i rutan för att även spara sökvägen lokalt."
        panel.nameFieldStringValue = "Nytt dokument.docx"
        panel.allowedContentTypes = [wordType]
        panel.allowsOtherFileTypes = false
        panel.isExtensionHidden = false
        panel.accessoryView = remember
        guard panel.runModal() == .OK, let file = panel.url else { return nil }
        return (file, remember.state == .on)
    }

    static func option() -> NSButton {
        let button = NSButton(checkboxWithTitle: "Kom ihåg dokumentet i arbetsytan", target: nil, action: nil)
        button.state = .off
        button.allowsMixedState = false
        let explanation = "Spara sökvägen lokalt när Word-fönstret har kopplats. Då kan du öppna dokumentet från arbetsytan igen."
        button.toolTip = explanation
        button.setAccessibilityHelp(explanation)
        button.sizeToFit()
        return button
    }

    /// Show both complete local paths. Never put them in a notification or an agent snapshot.
    static func replacement(projectName: String, original: URL, proposed: URL) -> NSAlert? {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Byt sparat dokument i " + ConfigurationReview.quotedName(projectName) + "?"
        alert.informativeText = "När det nya Word-fönstret har kopplats byter Reprise den sparade sökvägen. "
            + "Den gamla filen och dess fönster lämnas i fred. Avbryt för att lämna allt som det är."
        let details = "Nuvarande dokument\n" + ConfigurationReview.quotedName(original.path)
            + "\n\nNytt dokument\n" + ConfigurationReview.quotedName(proposed.path)
        guard let preview = AppDelegate.documentPreview(details, title: "Sökvägar till Word-dokument") else { return nil }
        preview.frame.size.height = 140
        alert.accessoryView = preview
        let cancel = alert.addButton(withTitle: "Avbryt")
        let replace = alert.addButton(withTitle: "Skapa och byt dokument")
        replace.hasDestructiveAction = true
        alert.layout()
        cancel.keyEquivalent = "\u{1b}"
        cancel.keyEquivalentModifierMask = []
        replace.keyEquivalent = ""
        alert.window.defaultButtonCell = nil
        alert.window.initialFirstResponder = cancel
        return alert
    }
}
