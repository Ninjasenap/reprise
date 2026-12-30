import AppKit
import RepriseCore

/// How the user is told that a command did not do what was asked, when there is nothing to choose.
///
/// A dialog stops the work until it is answered. That is right for a choice and one click too many for a refusal.
/// So a refusal is a notice with the failure symbol when its text can be read before the notice goes. Two kinds
/// stay a dialog with one button: a text that is too long to read in that time, and a text that says windows or
/// saved data may be in a state the user has to check. Neither may vanish unread.
enum FailureReport: Equatable {
    case notice(String, StatusNotice.Kind)
    case dialog(title: String, message: String)

    /// The title of a failure that has none of its own. A notice leaves it out, since the symbol says the same.
    static let title = "Reprise kunde inte slutföra åtgärden"
    static let unconfirmedSave = "Reprise kunde inte bekräfta sparningen. Kontrollera listan över arbetsytor efter "
        + "omstart innan du försöker igen. Behåll databas och journalfiler tillsammans."
    static let invalidName = "Välj ett unikt namn med 1 till 40 tecken. Du kan ha upp till 12 arbetsytor."
    static let unknown = "Kontrollera fönstren i Dock och behörigheten för fönsterstyrning."

    /// Windows may still be hidden or out of place, or the saved list is not the one in use. A dialog at any length.
    static let mustBeRead: [Desktop.Problem] = [.incomplete, .partialPlacement, .retryPlacement, .externalEdit, .restart]

    /// What a command that threw shows.
    static func of(_ error: any Error) -> FailureReport {
        // The window is linked, so this is a notice and not a failure. It was a notice at any length before.
        if let misfit = error as? ZoneMisfit { return .notice(misfit.text, .warning) }
        if let failure = error as? ProjectBook.Failure {
            return failure == .invalidLocation ? .dialog(title: title, message: unconfirmedSave) : brief(invalidName)
        }
        if let problem = error as? Desktop.Problem {
            return mustBeRead.contains(problem) ? .dialog(title: title, message: problem.rawValue)
                : brief(problem.rawValue, kind(of: problem))
        }
        // Without a text of its own, nothing is known about what the command left behind.
        guard error is LocalizedError else { return .dialog(title: title, message: unknown) }
        return brief(error.localizedDescription, kind(of: error))
    }

    /// A failure with a title of its own, such as "Word-fönstret kunde inte kopplas". As a notice the title
    /// comes first, since the detail alone does not say what failed. The callers pass the fixed text of the
    /// error, so a text that says what the user has to check is known by its words and stays a dialog here too.
    static func titled(_ title: String, _ detail: String) -> FailureReport {
        let text = title + ". " + detail
        let check = mustBeRead.contains { $0.rawValue == detail }
        return !check && StatusNotice.holds(text) ? .notice(text, .failure) : .dialog(title: title, message: detail)
    }

    private static func brief(_ text: String, _ kind: StatusNotice.Kind = .failure) -> FailureReport {
        StatusNotice.holds(text) ? .notice(text, kind) : .dialog(title: title, message: text)
    }

    /// A warning when the command did part of what was asked and the text says what is left to look at.
    /// Otherwise a failure.
    static func kind(of error: any Error) -> StatusNotice.Kind {
        if error is ZoneMisfit || error as? Desktop.Problem == .unsupported { return .warning }
        if let failure = error as? AutoLinkFailure, failure != .forgotten { return .warning }
        if case .partial = error as? ResourceRecall.Failure { return .warning }
        return .failure
    }
}

extension AppDelegate {
    func show(_ report: FailureReport) {
        switch report {
        case .notice(let text, let kind): inform(text, kind)
        case .dialog(let title, let message): _ = prompt(title, message: message, button: "OK")
        }
    }
}
