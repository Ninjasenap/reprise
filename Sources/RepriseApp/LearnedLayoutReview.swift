import AppKit
import RepriseCore

/// Builds the approval dialog for a display layout learned from repeated manual adjustments.
/// The caller presents the alert and revalidates state before applying anything.
@MainActor
enum LearnedLayoutReview {
    /// `widths` holds the adjusted column percentages from each visit, oldest first.
    static func alert(project: String, display: String, previous: ZoneTemplate, replacement: ZoneTemplate,
                      overridesDisplay: Bool, widths: [[Int]], area: CGSize) -> NSAlert {
        let workspace = ConfigurationReview.quotedName(project)
        let screen = ConfigurationReview.quotedName(display)
        let examples = widths.map(ratios).joined(separator: ", ")
        let current = overridesDisplay ? "Skriver över skärmens egen layout" : "Nu"

        let alert = NSAlert()
        alert.alertStyle = overridesDisplay ? .warning : .informational
        alert.messageText = overridesDisplay
            ? "Ersätt skärmens egen layout med dina bredder?"
            : "Använd dina bredder på den här skärmen?"
        alert.informativeText = [
            "Gäller arbetsytan \(workspace) på skärmen \(screen), även för andra fönstergrupper.",
            "\(widths.count) besök med samma fönster i samma ordning, äldst först  \(examples)",
            "Varje kolumn ligger inom \(ZoneLearning.tolerance) procentenheter från det senaste besöket.",
            "\(current)  \(details(previous))",
            "Förslag  \(details(replacement))",
            "Bara skärmens inställning sparas. Inga fönster flyttas. Arbetsytans standard och listan med layouter ändras inte."
        ].joined(separator: "\n")
        alert.accessoryView = LayoutDiagram(template: replacement, width: area.width, height: area.height)

        let approve = alert.addButton(withTitle: overridesDisplay ? "Ersätt skärmens layout" : "Använd på skärmen")
        let decline = alert.addButton(withTitle: "Avbryt")
        approve.hasDestructiveAction = overridesDisplay
        decline.keyEquivalent = "\u{1b}"
        // Layout assigns Return to the first button, so clear it afterwards.
        alert.layout()
        approve.keyEquivalent = ""
        alert.window.defaultButtonCell = nil
        alert.window.initialFirstResponder = decline
        return alert
    }

    private static func details(_ template: ZoneTemplate) -> String {
        // Built-in thirds are equal, although their stored percentages are rounded.
        let columns = template.presetLayout == .thirds ? "tre lika breda kolumner" : ratios(template.widths)
        let rows = template.rows == 1 ? "1 rad" : "\(template.rows) rader"
        return "\(ConfigurationReview.quotedName(template.name)) · \(columns) · \(rows)"
    }

    private static func ratios(_ widths: [Int]) -> String {
        widths.map { String($0) }.joined(separator: "/")
    }
}
