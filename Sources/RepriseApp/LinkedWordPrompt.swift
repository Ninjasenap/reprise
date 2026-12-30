import AppKit

/// The caller checks each first-button response separately, before lookup and before storage.
@MainActor
enum LinkedWordPrompt {
    static func consent(project: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Får Reprise läsa dokumentadresser i Word för \(ConfigurationReview.quotedName(project))?"
        alert.informativeText = "Reprise läser dokumentadressen i det kopplade Word-fönstret och kontrollerar "
            + "adresserna i andra Word-fönster för att se om samma dokument är öppet flera gånger.\n\n"
            + "Kontrollen sker lokalt. Du får granska sökvägen innan något sparas."
        addButtons(to: alert, confirm: "Läs adresser")
        return alert
    }

    static func save(project: String, previous: URL?, proposed: URL) -> NSAlert {
        let replacing = previous != nil
        let alert = NSAlert()
        alert.alertStyle = replacing ? .warning : .informational
        alert.messageText = (replacing ? "Ersätt den sparade sökvägen i " : "Spara dokumentets sökväg i ")
            + ConfigurationReview.quotedName(project) + "?"

        let preview = details(previous: previous, proposed: proposed).flatMap {
            AppDelegate.documentPreview($0, title: "Sökvägar till Word-dokument")
        }
        if let preview {
            preview.frame.size.height = replacing ? 160 : 112
            alert.accessoryView = preview
            alert.informativeText = "Reprise sparar bara sökvägen, och den stannar på den här datorn. "
                + "Filer, flikar, chatt och öppna fönster lämnas oförändrade."
        } else {
            alert.alertStyle = .warning
            alert.informativeText = "Det går inte att visa hela sökvägen. Inget kan sparas."
        }
        addButtons(to: alert, confirm: replacing ? "Ersätt sökväg" : "Spara sökväg",
                   destructive: replacing, enabled: preview != nil)
        return alert
    }

    private static func details(previous: URL?, proposed: URL) -> String? {
        guard let new = exactPath(proposed) else { return nil }
        guard let previous else { return "Ny sökväg\n" + new }
        guard let old = exactPath(previous) else { return nil }
        // Canonically equivalent names may look identical despite different file URL bytes.
        let distinguish = old == new && !old.utf8.elementsEqual(new.utf8)
        return "Sparad sökväg som ersätts\n" + old + (distinguish ? "\n" + previous.absoluteString : "")
            + "\n\nNy sökväg\n" + new + (distinguish ? "\n" + proposed.absoluteString : "")
    }

    /// Reject a URL if displaying just its local path would hide part of the address.
    private static func exactPath(_ url: URL) -> String? {
        let path = url.path(percentEncoded: false)
        guard url.baseURL == nil, url.isFileURL, path.hasPrefix("/") else { return nil }
        // URL(fileURLWithPath:) can normalize Unicode on macOS. Compare the original bytes instead.
        var parts = URLComponents()
        parts.scheme = "file"
        parts.host = ""
        parts.path = path
        guard parts.string?.utf8.elementsEqual(url.absoluteString.utf8) == true else { return nil }
        // A filename can contain invisible marks, including variation selectors.
        // Escape them after quoting, so a literal escape sequence stays distinct.
        var visible = ""
        for scalar in ConfigurationReview.quotedName(path).unicodeScalars {
            if scalar.properties.isDefaultIgnorableCodePoint {
                visible += "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
            } else {
                visible.unicodeScalars.append(scalar)
            }
        }
        return visible
    }

    private static func addButtons(to alert: NSAlert, confirm title: String,
                                   destructive: Bool = false, enabled: Bool = true) {
        let confirm = alert.addButton(withTitle: title)
        let cancel = alert.addButton(withTitle: "Avbryt")
        confirm.hasDestructiveAction = destructive
        confirm.isEnabled = enabled
        alert.layout()
        confirm.keyEquivalent = ""
        confirm.keyEquivalentModifierMask = []
        cancel.keyEquivalent = "\u{1b}"
        cancel.keyEquivalentModifierMask = []
        alert.window.defaultButtonCell = nil
        alert.window.initialFirstResponder = cancel
    }
}
