import AppKit
import RepriseCore

extension AppDelegate {
    static func savedTemplateAlert(_ template: ZoneTemplate, project: ProjectBook.Project,
                                   replaced: ZoneTemplate?, area: CGSize) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = replaced == nil ? .informational : .warning
        let name = ConfigurationReview.quotedName(template.name)
        alert.messageText = replaced == nil ? "Spara mallen \(name)?" : "Ersätt den sparade mallen \(name)?"

        var lines = ["Arbetsyta  \(ConfigurationReview.quotedName(project.name))"]
        if let replaced {
            lines.append("Sparad mall  \(layoutDetails(replaced))")
        }
        lines.append("Ny mall  \(layoutDetails(template))")
        lines.append("\nBara listan med sparade mallar ändras. Du stannar i samma arbetsyta. "
                     + "Standardlayouten och skärmarnas egna layouter behålls. Inga fönster flyttas.")
        lines.append("\nVälj Konfigurera med AI › Ångra inställningsändring… före nästa ändring, byte av arbetsyta eller avslut.")
        alert.informativeText = lines.joined(separator: "\n")
        return finishLayoutAlert(alert, template: template, area: area, replacing: replaced != nil,
                                 title: replaced == nil ? "Spara mall" : "Ersätt mall")
    }
}
