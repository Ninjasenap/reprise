import AppKit
import RepriseCore

extension AppDelegate {
    static func savedTemplateAlert(_ template: ZoneTemplate, project: ProjectBook.Project,
                                   replaced: ZoneTemplate?, area: CGSize) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = replaced == nil ? .informational : .warning
        let name = ConfigurationReview.quotedName(template.name)
        alert.messageText = replaced == nil ? "Spara layouten \(name) i listan?" : "Ersätt den sparade layouten \(name) i listan?"

        var lines = ["Arbetsyta  \(ConfigurationReview.quotedName(project.name))"]
        if let replaced {
            lines.append("Sparad layout  \(layoutDetails(replaced))")
        }
        lines.append("Ny layout  \(layoutDetails(template))")
        lines.append("\nBara listan med sparade layouter ändras. Du stannar i samma arbetsyta. "
                     + "Standardlayouten och skärmarnas egna layouter behålls. Inga fönster flyttas.")
        lines.append("\nVälj Inställningar › Ångra inställningsändring… före nästa ändring, byte av arbetsyta eller avslut.")
        alert.informativeText = lines.joined(separator: "\n")
        return finishLayoutAlert(alert, template: template, area: area, replacing: replaced != nil,
                                 title: replaced == nil ? "Spara i listan" : "Ersätt i listan")
    }
}
