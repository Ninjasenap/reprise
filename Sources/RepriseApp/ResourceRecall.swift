import Foundation
import RepriseCore
import RepriseMac

/// Reopens the saved resources of the current workspace after explicit consent.
/// The caller supplies a guard for visit, revision and screen.
@MainActor
enum ResourceRecall {
    /// Fixed texts only. Never carries paths, links or details of an unexpected error.
    enum Failure: LocalizedError, Equatable {
        case unconfirmed
        case word
        case edge
        /// Word succeeded before Edge failed. The reason is a fixed localized text, if known.
        case partial(reason: String?)
        case detail(String)

        var errorDescription: String? {
            switch self {
            case .unconfirmed:
                "Reprise kan inte bekräfta arbetsytans Edge-fönster. Granska arbetsytan igen."
            case .word:
                "Reprise kunde inte visa Word-dokumentet. Kontrollera Word innan du försöker igen."
            case .edge:
                "Reprise kunde inte slutföra steget i Edge. Kontrollera Edge innan du försöker igen."
            case .detail(let message): message
            case .partial(let reason):
                "Word-dokumentet visas, men steget i Edge slutfördes inte. "
                    + (reason ?? "Kontrollera Edge innan du försöker igen.")
            }
        }
    }

    static func run(
        resources: ProjectResources,
        preview: ProjectBrowser.Preview?,
        desktop: Desktop,
        stillCurrent: @MainActor () -> Bool
    ) async throws -> String {
        func check() throws {
            guard !Task.isCancelled, stillCurrent() else { throw Desktop.Problem.changed }
        }

        try check()
        try desktop.confirmCatalogue()
        guard resources.isSelection(of: desktop.active.options.resources) else { throw Desktop.Problem.changed }
        let project = desktop.active.id
        return try await sequence(
            resources,
            mode: preview?.mode,
            check: check,
            validateBrowser: {
                guard let preview else { throw Failure.unconfirmed }
                try desktop.browser.validate(preview, project: project)
            },
            showWord: {
                guard let document = resources.document else { return }
                let reused = try await reuseWord(check: {
                    try check()
                    try desktop.confirmCatalogue()
                }, lookup: {
                    try desktop.linkedDocument(document)
                }, verify: { linked in
                    try await WordDocument.verifyLinked(document, window: linked, stillCurrent: stillCurrent)
                }, focus: { linked in
                    // Focusing the original handle keeps its existing pin intact.
                    try desktop.focus(linked)
                })
                if !reused {
                    let window = try await WordDocument.open(document, stillCurrent: stillCurrent)
                    try check()
                    try desktop.confirmCatalogue()
                    try desktop.bindProjectWindow(window, to: project)
                }
            },
            showBrowser: { () async throws -> ManagedWindow in
                guard let preview else { throw Failure.unconfirmed }
                let window = try await desktop.browser.open(
                    project: project, preview: preview, stillCurrent: stillCurrent
                )
                try check()
                try desktop.confirmCatalogue()
                // Delivery requires a visible window, so bind and reveal it first.
                try desktop.bindProjectWindow(window, to: project)
                return window
            },
            sendLinks: { window in
                try desktop.confirmCatalogue()
                return try await desktop.browser.deliver(
                    resources, project: project, to: window, stillCurrent: stillCurrent
                )
            }
        )
    }

    /// Only absence at the first lookup permits an open request. A failed
    /// identity check or a replaced link cannot redirect focus to a new window.
    static func reuseWord<Window: AnyObject>(
        check: @MainActor () throws -> Void,
        lookup: @MainActor () throws -> Window?,
        verify: @MainActor (Window) async throws -> Void,
        focus: @MainActor (Window) throws -> Void
    ) async throws -> Bool {
        try check()
        let candidate = try lookup()
        try check()
        guard let candidate else { return false }
        try await verify(candidate)
        try check()
        guard try lookup() === candidate else { throw Desktop.Problem.changed }
        try check()
        try focus(candidate)
        return true
    }

    /// Orders the effects and maps their errors. Contains no app access, so tests can supply fakes.
    static func sequence<Window>(
        _ resources: ProjectResources,
        mode: ProjectBrowser.Preview.Mode?,
        check: @MainActor () throws -> Void,
        validateBrowser: @MainActor () throws -> Void,
        showWord: @MainActor () async throws -> Void,
        showBrowser: @MainActor () async throws -> Window,
        sendLinks: @MainActor (Window) async throws -> Bool
    ) async throws -> String {
        try check()
        guard resources.hasContent else { return "Arbetsytan har inga sparade resurser." }
        let wantsEdge = resources.hasWeb
        if wantsEdge, mode == nil || mode == .uncertain { throw Failure.unconfirmed }

        var status: [String] = []
        var wordShown = false
        var fallback = Failure.edge

        do {
            if wantsEdge && resources.document != nil {
                // Reject an outdated preview before Word is touched.
                try validateBrowser()
                try check()
            }

            if resources.document != nil {
                fallback = .word
                try await showWord()
                try check()
                wordShown = true
                fallback = .edge
                status.append("Word-dokumentet visas.")
            }

            if wantsEdge {
                // The session may have changed while Word was opening.
                try validateBrowser()
                try check()
                let window = try await showBrowser()
                try check()

                var delivered = false
                if mode == .launch || mode == .send {
                    delivered = try await sendLinks(window)
                    try check()
                }
                // A successful delivery does not prove that the pages have loaded.
                status.append(delivered
                    ? "Länkarna har skickats till arbetsytans Edge-fönster. Kontrollera att sidorna har laddats."
                    : "Arbetsytans Edge-fönster visas. Inga länkar skickades den här gången.")
            }
        } catch {
            // Cancellation or a stale workspace takes precedence over any error it caused.
            try check()
            if error is CancellationError || error as? Desktop.Problem == .changed { throw error }
            // Only our fixed descriptions can cross the resource boundary.
            let reason = (error as? Desktop.Problem)?.rawValue
                ?? (error as? WordDocument.Failure)?.rawValue
                ?? ProjectBrowser.recallMessage(for: error)
            if wordShown { throw Failure.partial(reason: reason) }
            if let reason { throw Failure.detail(reason) }
            throw fallback
        }
        return status.joined(separator: " ")
    }

    /// Contains private paths and links. Show locally during review and never log it.
    static func describe(_ resources: ProjectResources, mode: ProjectBrowser.Preview.Mode?) -> String {
        guard resources.hasContent else { return "Arbetsytan har inga sparade resurser." }
        var sections = ["Valen gäller bara det här bytet. Kopplade fönster kan visas även om du väljer bort Word eller Edge. Du väljer placering separat."]
        if let document = resources.document {
            sections.append("Word visar dokumentet om det redan är öppet. Annars öppnas det.\n" + document.path)
        }
        if resources.hasWeb {
            switch mode {
            case .launch, .send:
                let destination = mode == .launch
                    ? "Länkar till ett nytt Edge-fönster"
                    : "Länkar till arbetsytans öppna Edge-fönster"
                let chat = resources.chat == nil ? "" : "\nChatten öppnas på webben i Edge, inte i ChatGPT-appen."
                sections.append(destination + chat + "\n" + resources.webLinks.joined(separator: "\n"))
                sections.append("""
                Edge sparar en separat profil på datorn även när du stänger Edge eller Reprise. \
                Profilen är inget eget konto. Du kan behöva logga in. \
                Reprise skickar listan högst en gång per session.
                """)
            case .reuse:
                sections.append("Edge visar de flikar som är öppna nu. Reprise har redan skickat länkar till det här fönstret och skickar inga fler.")
            case .recovered:
                sections.append("Edge visar de flikar som är öppna nu. Reprise skickar inga länkar till en återkopplad session.")
            case .uncertain, nil:
                sections.append("Reprise kan inte bekräfta vilka länkar som nått Edge. Inga länkar skickas. Kontrollera flikarna i Edge.")
            }
        }
        if resources.document != nil || (resources.hasWeb && mode != .uncertain && mode != nil) {
            sections.append("Valda fönster kan tas fram från Dock, läggas överst och kopplas till arbetsytan.")
        }
        return sections.joined(separator: "\n\n")
    }

    static func edgeTitle(for mode: ProjectBrowser.Preview.Mode?) -> String {
        switch mode {
        case .launch: "Öppna Edge och skicka länkarna"
        case .send: "Skicka länkar till öppet Edge-fönster"
        case .reuse: "Visa öppet Edge-fönster utan att skicka länkar"
        case .recovered: "Visa återkopplat Edge-fönster utan att skicka länkar"
        case .uncertain, nil: "Kontrollera Edge innan du öppnar fler länkar"
        }
    }
}
