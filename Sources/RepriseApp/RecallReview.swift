import AppKit
import RepriseCore

/// Builds the final recall approval without showing it or executing anything.
/// The caller runs the alert and passes its response to `selection(_:)`.
@MainActor
struct RecallReview {
    private static let longList = 90

    let alert: NSAlert
    let arrange: NSButton?
    let canChoose: Bool
    private let options: RecallOptions
    private let template: ZoneTemplate
    /// False when content that needs review could not be displayed.
    private let ready: Bool

    init(project: String, apps: [String], placement: RecallPlacement, display: String, area: CGSize,
         missing: Bool, options: RecallOptions, canArrange: Bool, summary: String?) {
        let name = ConfigurationReview.quotedName(project)
        let arranges = canArrange && !missing
        let choosable = options.buttons.contains { $0.isEnabled }

        let labels = apps.map(ConfigurationReview.quotedName)
        let list = labels.joined(separator: ", ")
        let scrollsList = list.count > Self.longList
        var sections: [String] = []
        if let summary, !summary.isEmpty { sections.append(summary) }
        if scrollsList { sections.append("Kopplade appar\n" + labels.joined(separator: "\n")) }
        let document = sections.isEmpty ? nil : sections.joined(separator: "\n\n")

        var lines = [apps.isEmpty ? "Inga kopplade fönster"
            : scrollsList ? "Kopplade appar visas i listan nedan." : "Kopplade appar · " + list]
        if missing {
            lines.append("Fönsterstyrning saknas. Bara arbetsytan kan bytas.")
        } else if arranges {
            lines.append("\(placement.summary) på \(ConfigurationReview.quotedName(display))")
            lines.append("Fästa och minimerade fönster undantas. "
                + ZoneOrder(template: placement.template).guidance)
        } else {
            lines.append("Fönstrens placering behålls.")
        }

        var checkbox: NSButton?
        var diagram: LayoutDiagram?
        if arranges {
            let button = NSButton(checkboxWithTitle: "Ordna kopplade fönster på den här skärmen",
                                  target: nil, action: nil)
            button.state = placement.isExplicit ? .on : .off
            checkbox = button
            diagram = LayoutDiagram(template: placement.template, width: area.width, height: area.height,
                                    compact: document != nil)
        }
        let preview = document.flatMap { AppDelegate.documentPreview($0, title: "Innehåll i " + name) }
        let accessory = AppDelegate.optionAccessory(preview: preview, options: options.buttons,
                                                    option: checkbox, diagram: diagram)
        let needsAccessory = document != nil || checkbox != nil || !options.buttons.isEmpty
        let described = options.buttons.isEmpty || (!missing && summary?.isEmpty == false)
        let validArea = !arranges || !placement.template.frames(in: CGRect(origin: .zero, size: area)).isEmpty
        let complete = validArea && described && (document == nil || preview != nil)
            && (!needsAccessory || accessory != nil)

        let alert = NSAlert()
        alert.messageText = "Ta fram \(name)?"
        alert.informativeText = complete ? lines.joined(separator: "\n")
            : "Innehållet kunde inte visas. Avbryt och försök igen."
        alert.accessoryView = accessory
        let primary = alert.addButton(withTitle: choosable ? "Byt med mina val" : "Byt arbetsyta")
        let cancel = alert.addButton(withTitle: "Avbryt")
        let skip = choosable ? alert.addButton(withTitle: "Byt utan att öppna") : nil
        primary.isEnabled = complete
        skip?.isEnabled = complete
        alert.layout()
        cancel.keyEquivalent = "\u{1b}"
        cancel.keyEquivalentModifierMask = []
        // Disarm Return after AppKit has assigned its default button.
        skip?.keyEquivalent = ""
        primary.keyEquivalent = ""
        alert.window.defaultButtonCell = nil
        alert.window.initialFirstResponder = cancel

        self.alert = alert
        self.arrange = checkbox
        self.canChoose = choosable
        self.options = options
        self.template = placement.template
        self.ready = complete
    }

    /// Returns the approved scope, or nil for cancel and any response that was not offered.
    /// Arrangement is a separate choice and still applies when resources are skipped.
    func selection(_ response: NSApplication.ModalResponse) throws
        -> (resources: ProjectResources, layout: ZoneTemplate?)? {
        guard ready else { return nil }
        let skip: Bool
        switch response {
        case .alertFirstButtonReturn: skip = false
        case .alertThirdButtonReturn where canChoose: skip = true
        default: return nil
        }
        return (resources: try options.selected(skip: skip), layout: arrange?.state == .on ? template : nil)
    }
}
