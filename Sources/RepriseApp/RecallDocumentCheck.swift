import Foundation
import RepriseCore
import RepriseMac

/// Checks a saved Word document after the exact selection has been approved and before the switch.
/// Does not launch an app or alter the saved link.
@MainActor
enum RecallDocumentCheck {
    /// Returns the approved selection, the selection without its document, or nil on cancel.
    /// `approveOmission` receives an explanation and the exact resources that would remain.
    /// A ready result covers metadata only, so the usual Word checks are still required.
    static func confirmed(
        _ selection: ProjectResources,
        validate: () throws -> Void,
        inspect: (URL) -> WordDocument.Availability = WordDocument.availability(of:),
        approveOmission: (String, ProjectResources) -> Bool
    ) throws -> ProjectResources? {
        try validate()
        // Skipped or unchecked documents must not be inspected.
        guard let document = selection.document else { return selection }

        let availability = inspect(document)
        // Callbacks may be reentrant, so the approved state is checked again after each one.
        try validate()

        let reason: String
        switch availability {
        case .ready:
            return selection
        case .missing:
            reason = "Word-dokumentet saknas på den sparade platsen."
        case .uncertain:
            reason = "Reprise kan inte verifiera Word-dokumentet."
        }

        let remaining = try withoutDocument(selection)
        let approved = approveOmission(explanation(reason), remaining)
        try validate()
        return approved ? remaining : nil
    }

    private static func withoutDocument(_ selection: ProjectResources) throws -> ProjectResources {
        guard selection.hasWeb else { return .empty }
        return try ProjectResources(tabs: selection.tabs, chat: selection.chat, document: nil)
    }

    private static func explanation(_ reason: String) -> String {
        """
        \(reason) Reprise hoppar över dokumentet och behåller länken. \
        Redan kopplade fönster kan visas vid bytet.
        """
    }
}
