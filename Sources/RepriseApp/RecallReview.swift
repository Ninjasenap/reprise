import AppKit
import RepriseCore

/// Builds the final recall approval without showing it or executing anything.
/// The caller runs the alert and passes its response to `selection(_:)`.
@MainActor
struct RecallReview {
    private static let longList = 90
    /// Said in place of a list of apps that is too long for the text of the alert.
    static let listedBelow = "Kopplade appar visas överst i listan nedan."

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
        let described = summary?.isEmpty == false
        var sections: [String] = []
        // First in the list, since the text above the list points to it. Alone, the apps stand one on each line.
        // Before a description of resources they are one paragraph, so that the description is still in view.
        if scrollsList { sections.append("Kopplade appar\n" + (described ? list : labels.joined(separator: "\n"))) }
        if let summary, described { sections.append(summary) }
        let document = sections.isEmpty ? nil : sections.joined(separator: "\n\n")

        var lines = [apps.isEmpty ? "Inga kopplade fönster"
            : scrollsList ? Self.listedBelow : "Kopplade appar · " + list]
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
        let explained = options.buttons.isEmpty || (!missing && described)
        let validArea = !arranges || !placement.template.frames(in: CGRect(origin: .zero, size: area)).isEmpty
        let complete = validArea && explained && (document == nil || preview != nil)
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

    /// The workspace that a request from search switches to at once, or nil when it is reviewed first. A review has
    /// something to show only for a layout that would arrange windows or for saved resources that could be opened.
    /// More than one reading is settled first, and the workspace in view is reviewed, since there is nothing to
    /// switch to and the review is where its windows can be arranged. Saved resources are reviewed also without
    /// window control, so that the review can say that they will not be opened.
    static func direct(_ requests: [LocalRecall], projects: [ProjectBook.Project], active: UUID?) -> UUID? {
        guard requests.count == 1, let plan = requests.first, plan.template == nil, plan.target != active,
              let project = projects.first(where: { $0.id == plan.target }),
              !project.options.resources.hasContent else { return nil }
        return plan.target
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
