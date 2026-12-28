import AppKit
import RepriseCore

/// Detached checkboxes for choosing which saved resources to reopen.
/// Holds its own copy of the resources and never opens or stores anything.
@MainActor
final class RecallOptions {
    private let resources: ProjectResources
    private let wordButton: NSButton?
    private let edgeButton: NSButton?
    private let edgeAvailable: Bool

    /// Present groups only, always in Word then Edge order.
    var buttons: [NSButton] { [wordButton, edgeButton].compactMap { $0 } }

    init(resources: ProjectResources, edgeTitle: String, edgeAvailable: Bool = true) {
        self.resources = resources
        self.edgeAvailable = edgeAvailable
        wordButton = resources.document == nil ? nil : Self.checkbox("Visa dokumentet i Word")
        edgeButton = resources.hasWeb ? Self.checkbox(edgeTitle, enabled: edgeAvailable) : nil
    }

    /// Returns only explicitly checked groups. Mixed counts as off.
    func selected(skip: Bool) throws -> ProjectResources {
        guard !skip else { return .empty }
        let word = wordButton?.state == .on
        // The approved scope stays fixed even if the control is later re-enabled.
        let edge = edgeAvailable && edgeButton?.state == .on
        guard word || edge else { return .empty }
        return try ProjectResources(
            tabs: edge ? resources.tabs : [],
            chat: edge ? resources.chat : nil,
            document: word ? resources.document : nil
        )
    }

    private static func checkbox(_ title: String, enabled: Bool = true) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        button.isEnabled = enabled
        button.state = enabled ? .on : .off
        return button
    }
}
