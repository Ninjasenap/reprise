import Foundation
import RepriseCore
import RepriseMac

/// Reopens the saved resources of the current workspace after explicit consent.
/// The caller supplies a guard for visit, revision and screen.
@MainActor
enum ResourceRecall {
    static func run(
        resources: ProjectResources,
        desktop: Desktop,
        stillCurrent: @MainActor () -> Bool
    ) async throws -> String {
        func check() throws {
            guard !Task.isCancelled, stillCurrent() else { throw Desktop.Problem.changed }
        }

        try check()
        guard resources.hasContent else { return "Arbetsytan har inga sparade resurser." }
        let project = desktop.active.id
        var status: [String] = []

        do {
            if let document = resources.document {
                if let linked = try desktop.linkedDocument(document) {
                    // Focusing keeps the existing link and any pin intact.
                    try desktop.focus(linked)
                } else {
                    let window = try await WordDocument.open(document, stillCurrent: stillCurrent)
                    try check()
                    try desktop.bindProjectWindow(window, to: project)
                }
                try check()
                status.append("Word-dokumentet visas.")
            }

            if !resources.tabs.isEmpty || resources.chat != nil {
                try check()
                let window = try await desktop.browser.open(project: project, stillCurrent: stillCurrent)
                try check()
                // Delivery requires a visible window, so bind and reveal it first.
                try desktop.bindProjectWindow(window, to: project)
                try check()
                let delivered = try await desktop.browser.deliver(
                    resources, project: project, to: window, stillCurrent: stillCurrent
                )
                try check()
                // A successful delivery does not prove that the pages have loaded.
                status.append(delivered
                    ? "Länkarna har skickats till arbetsytans Edge-fönster. Kontrollera att sidorna har laddats."
                    : "Arbetsytans Edge-fönster visas. Inga länkar skickades vid det här bytet.")
            }
        } catch {
            // A stale workspace takes precedence over any error it caused.
            try check()
            throw error
        }
        return status.joined(separator: " ")
    }

    /// Contains private paths and links. Show it locally before consent and never log it.
    static func describe(_ resources: ProjectResources) -> String {
        guard resources.hasContent else { return "Arbetsytan har inga sparade resurser." }
        var sections: [String] = []

        if let document = resources.document {
            sections.append("Dokument som visas i Word\n" + document.path)
        }
        if !resources.tabs.isEmpty {
            sections.append("Sparade webbsidor för Edge\n" + resources.tabs.joined(separator: "\n"))
        }
        if let chat = resources.chat {
            sections.append("Chatt som öppnas på webben i Edge, inte i ChatGPT-appen\n" + chat)
        }
        if !resources.tabs.isEmpty || resources.chat != nil {
            sections.append("""
            Edge använder en separat profil för arbetsytan. Profilen sparas på datorn och finns kvar \
            när du stänger Edge eller Reprise. Den är inte ett eget konto, och du kan behöva logga in \
            på webbplatserna. Länkarna skickas högst en gång till samma Edge-fönster. \
            Efter en återkoppling behåller Reprise de öppna flikarna och skickar inga länkar \
            till den sessionen. En ny session kan öppnas om den tidigare har avslutats.
            """)
        }
        sections.append("""
        Fönster som redan är öppna kan påverkas. De kan tas fram från Dock, läggas överst och kopplas \
        till arbetsytan. Reprise ändrar inte deras storlek eller placering i det här steget.
        """)
        return sections.joined(separator: "\n\n")
    }
}
