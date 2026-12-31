import CoreGraphics
import Foundation
import RepriseCore

/// Text from a client, an app bundle or a saved name, made safe to show beside Reprise's own words.
enum AssistantText {
    /// Accents that one letter may carry. A longer pile is drawn over the lines above and below.
    private static let maximumMarks = 4

    /// Without line breaks, control characters, direction marks and other invisible characters, so that the text
    /// cannot imitate another line or reorder what stands beside it. A break becomes a space. Spacing is kept, for
    /// text that is already laid out.
    static func plain(_ raw: String) -> String {
        var result = String.UnicodeScalarView()
        var marks = 0
        for scalar in raw.unicodeScalars {
            let properties = scalar.properties
            // An emoji needs its variation selector. Every other invisible character is dropped.
            if properties.isDefaultIgnorableCodePoint || properties.isBidiControl {
                if properties.isVariationSelector, marks < maximumMarks {
                    marks += 1
                    result.append(scalar)
                }
                continue
            }
            switch properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .spaceSeparator:
                result.append(" ")
                marks = 0
            case .format, .surrogate:
                continue
            case .nonspacingMark, .enclosingMark, .spacingMark:
                marks += 1
                if marks <= maximumMarks { result.append(scalar) }
            default:
                result.append(properties.isWhitespace ? " " : scalar)
                marks = 0
            }
        }
        return String(result)
    }

    /// One line of at most `limit` characters, with single spaces.
    static func line(_ raw: String, limit: Int = 80) -> String {
        let text = plain(raw).split(separator: " ").joined(separator: " ")
        return text.count <= limit ? text : String(text.prefix(max(1, limit - 1))) + "…"
    }
}

/// What a request would do, worked out against the state at one moment. The user is asked about exactly this, and a
/// yes applies to exactly this: it is worked out again before the change, and any difference stops the change.
struct AssistantEffects: Equatable {
    /// One line for the heading and the menu.
    var title: String
    /// Everything that is created, changed, removed, cleared or switched, one thing on each line. Can hold saved
    /// links and other private values. It is shown on this Mac and never put in a reply or in `reprise_status`.
    var lines: [String] = []
    /// What `reprise_undo` cannot bring back. Any entry means that the change needs a yes.
    var permanent: [String] = []
    /// The identity of what is touched, for the comparison. A name alone could mean something else by then.
    var binding: [String] = []
    /// The touched workspaces as they are and as they would become, for the comparison.
    var catalogue: [ProjectBook.Project] = []

    /// More than this cannot be read in a question. Such a request is refused and never asked about in part.
    static let maximumLength = 12_000

    var isReadable: Bool { (lines + permanent).reduce(0) { $0 + $1.count } <= Self.maximumLength }

    static let changedText = "Det som frågan gällde har ändrats sedan den ställdes, så svaret gäller inte längre. "
        + "Inget har ändrats. Be om ändringen igen om den fortfarande behövs."

    /// A yes applies to what the question described and to nothing else. Without a question there is nothing to
    /// compare, and `now` is not worked out.
    static func confirm(_ expected: AssistantEffects?, now: () throws -> AssistantEffects) throws {
        guard let expected else { return }
        guard try now() == expected else { throw AssistantFailure(changedText) }
    }

    /// "A, B och C".
    static func listed(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " och " + last
    }

    /// A name inside a sentence.
    static func name(_ raw: String) -> String {
        let text = AssistantText.line(raw, limit: 60)
        return text.isEmpty ? "utan namn" : text
    }
}

// MARK: - What each request does

extension AssistantEffects {
    static func switching(client: String, from: ProjectBook.Project, to: ProjectBook.Project,
                          hidesUnlinked: Bool, reopens: Bool) -> AssistantEffects {
        let there = name(to.name)
        var effects = AssistantEffects(title: "\(client) vill byta till \(there).",
                                       binding: ["switch", from.id.uuidString, to.id.uuidString])
        guard from.id != to.id else {
            effects.lines = ["\(there) är redan aktiv. Inget ändras."]
            return effects
        }
        effects.lines = ["Byter arbetsyta från \(name(from.name)) till \(there).", hidden(there, unlinked: hidesUnlinked)]
        if reopens { effects.lines.append("Stängda appar som är kopplade till \(there) kan öppnas.") }
        return effects
    }

    private static func hidden(_ workspace: String, unlinked: Bool) -> String {
        unlinked ? "Fönster som inte hör till \(workspace) göms. Inget stängs."
            : "Fönster som bara är kopplade till andra arbetsytor göms. Inget stängs."
    }

    /// An app that the request links, as it was found.
    struct Link: Equatable {
        var name: String
        var bundleID: String
        var location: String = ""
        /// The number that `reprise_windows` gave the window. Nil for the app's latest window.
        var window: Int?
        /// Counted from one.
        var zone: Int?
        /// Counted from one. Nil for the screen in use.
        var display: Int?
        /// The screen and zone as they are saved, which numbers alone do not identify.
        var place: String?
    }

    struct Unlink: Equatable {
        var name: String
        var bundleID: String
        var location: String = ""
    }

    struct Arrangement {
        var client: String
        var workspace: String
        /// Nil for a workspace that is to be created.
        var project: UUID?
        var active: ProjectBook.Project
        /// The new layout in words, such as "26/37/37, 1 rad".
        var layout: String?
        /// The layout that it replaces on the screen in use, in the same words.
        var current: String?
        /// Screens whose own layout the new one replaces.
        var displays = 0
        var links: [Link] = []
        var unlinks: [Unlink] = []
        /// Linked apps whose zone does not exist in the new layout.
        var strays: [String] = []
        /// Installation-qualified keys matching `strays` when approval must bind across duplicate names.
        var strayKeys: [String] = []
        var show = true
        var hidesUnlinked = true
    }

    private static func disambiguatedNames<T>(in items: [T], name: (T) -> String, location: (T) -> String) -> [String] {
        func folded(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        let counts = Dictionary(items.map { (folded(name($0)), 1) }, uniquingKeysWith: +)
        return items.map { item in
            let base = Self.name(name(item))
            let loc = location(item)
            return counts[folded(name(item)), default: 0] > 1 && !loc.isEmpty ? "\(base) (\(loc))" : base
        }
    }

    static func arranging(_ plan: Arrangement) -> AssistantEffects {
        let workspace = name(plan.workspace)
        let visible = plan.project == plan.active.id || plan.show
        var effects = AssistantEffects(
            title: "\(plan.client) vill \(plan.project == nil ? "skapa" : "ändra") arbetsytan \(workspace).",
            binding: ["arrange", plan.project?.uuidString ?? "new " + plan.workspace.lowercased(),
                      plan.active.id.uuidString, plan.show ? "show" : "stay"])
        if plan.project == nil { effects.lines.append("Skapar arbetsytan \(workspace).") }
        if let layout = plan.layout {
            if plan.project == nil { effects.lines.append("Zonlayout: \(layout).") } else {
                let screens = plan.displays == 0 ? ""
                    : ", även den egna layouten för \(plan.displays) skärm\(plan.displays == 1 ? "" : "ar")"
                let old = plan.current.map { " (\($0))" } ?? ""
                effects.lines.append("Byter zonlayout till \(layout). Den nuvarande layouten\(old) ersätts\(screens).")
            }
            effects.binding.append("layout \(layout) \(plan.current ?? "-") \(plan.displays)")
        }
        if !plan.strays.isEmpty {
            effects.lines.append("Blir utan zon i den nya layouten: \(listed(plan.strays.map(name))). "
                + "De är kvar som kopplade.")
            let keys = plan.strayKeys.isEmpty ? plan.strays : plan.strayKeys
            effects.binding += keys.map { "stray " + $0 }
        }
        if !plan.links.isEmpty {
            let linkNames = disambiguatedNames(in: plan.links, name: \.name, location: \.location)
            let apps = zip(plan.links, linkNames).map { link, label in
                label + (link.window.map { " (fönster \($0))" } ?? "") + (link.zone.map { " i zon \($0)" } ?? "")
                    + (link.display.map { " på skärm \($0)" } ?? "")
            }
            effects.lines.append("Kopplar \(listed(apps)) till \(workspace)."
                + (visible ? " Stängda appar bland dem öppnas." : ""))
            effects.binding += plan.links.map {
                "link \($0.bundleID.lowercased()) \($0.window ?? 0) \($0.place ?? "-")"
                    + ($0.location.isEmpty ? "" : " " + $0.location.lowercased())
            }
        }
        if !plan.unlinks.isEmpty {
            let unlinkNames = disambiguatedNames(in: plan.unlinks, name: \.name, location: \.location)
            effects.lines.append("Kopplar loss \(listed(unlinkNames)) från \(workspace)."
                + (visible ? " Deras fönster minimeras." : ""))
            effects.binding += plan.unlinks.map {
                "unlink " + $0.bundleID.lowercased() + ($0.location.isEmpty ? "" : " " + $0.location.lowercased())
            }
        }
        if plan.show, plan.project != plan.active.id {
            effects.lines.append("Byter till \(workspace). " + hidden(workspace, unlinked: plan.hidesUnlinked))
        }
        if effects.lines.isEmpty { effects.lines = ["Inget ändras i arbetsytan \(workspace)."] }
        return effects
    }

    /// One of the general switches, with the name it has in the settings.
    struct Toggle: Equatable {
        var label: String
        var before: Bool
        var after: Bool
        /// What also happens when the switch is turned this way.
        var note: String?
    }

    /// `proposal` is nil when only general switches are changed.
    static func configuring(client: String, proposal: ConfigurationProposal?, toggles: [Toggle]) -> AssistantEffects {
        var effects = AssistantEffects(title: "\(client) vill ändra inställningar.", binding: ["configure"])
        for toggle in toggles where toggle.before != toggle.after {
            effects.lines.append("\(toggle.label)  \(toggle.after ? "På" : "Av"), tidigare \(toggle.before ? "På" : "Av")")
            if let note = toggle.note { effects.lines.append(note) }
            effects.binding.append("\(toggle.label) \(toggle.after)")
        }
        if let proposal {
            effects.permanent = losses(proposal)
            if !effects.lines.isEmpty { effects.lines.append("") }
            effects.lines += ConfigurationReview.summary(proposal).components(separatedBy: "\n")
            // Only the workspaces that the change touches. Work in another one meanwhile does not matter.
            let before = proposal.before.projects, after = proposal.after.projects
            effects.catalogue = before.filter { old in !after.contains(old) } + after.filter { new in !before.contains(new) }
        }
        if effects.lines.isEmpty { effects.lines = ["Inställningarna har redan de här värdena. Inget ändras."] }
        return effects
    }

    /// What a settings change deletes for good. `reprise_undo` puts back names, layouts, zones, saved layouts,
    /// linked web pages and the other choices. It never turns learning on again and never brings back its history,
    /// and a removed workspace comes back without both.
    static func losses(_ proposal: ConfigurationProposal) -> [String] {
        var lines: [String] = []
        for old in proposal.before.projects {
            let title = ConfigurationReview.quotedName(old.name)
            guard let new = proposal.after.projects.first(where: { $0.id == old.id }) else {
                lines.append("Arbetsytan \(title) tas bort med sina inställningar, kopplingar och sin inlärningshistorik.")
                continue
            }
            if old.options.learning, !new.options.learning {
                lines.append("Inlärningen för \(title) stängs av och dess historik raderas. Ångra slår inte på den igen.")
            } else if old.options.history != new.options.history {
                lines.append("Inlärningshistorik för \(title) raderas.")
            }
        }
        return lines
    }

    /// `parts` says what would be taken back, in the order it is done.
    static func undoing(client: String, change: UUID, summary: String, parts: [String]) -> AssistantEffects {
        AssistantEffects(title: "\(client) vill ångra AI:ns senaste ändring.",
                         lines: ["Ångrar: \(summary)"] + parts + ["Det som du har ändrat sedan dess rörs inte."],
                         binding: ["undo", change.uuidString])
    }
}

// MARK: - Acting, asking or refusing

/// Decides what happens to a request that would change something. Pure, so that every combination can be tested.
enum AssistantGate {
    /// Whether the user can see and answer a question now.
    enum Presence: Equatable {
        case here, locked, unknown

        /// `session` is what the window server says about the login session. No answer is no proof of a user.
        init(session: [String: Any]?) {
            guard let session else {
                self = .unknown
                return
            }
            let locked = session["CGSSessionScreenIsLocked"] as? Bool == true
            // Another user has taken over the screen with fast user switching.
            let away = session["kCGSSessionOnConsoleKey"] as? Bool == false
            self = locked || away ? .locked : .here
        }

        @MainActor static func current() -> Presence {
            Presence(session: CGSessionCopyCurrentDictionary() as? [String: Any])
        }

        /// What a client is told. Nil when the user is at the screen.
        var refusal: String? {
            switch self {
            case .here: nil
            case .locked: AssistantGate.lockedText
            case .unknown: AssistantGate.unknownText
            }
        }
    }

    enum Decision: Equatable {
        case act, ask
        case refuse(String)
    }

    static let lockedText = "Skärmen är låst eller används av en annan inloggad användare. Inget har ändrats och "
        + "ingen fråga har ställts. Försök igen när användaren är tillbaka vid datorn."
    static let unknownText = "Reprise kan inte avgöra om skärmen är låst. Inget har ändrats och ingen fråga har ställts."
    static let waitingText = "Reprise väntar redan på användarens svar på en annan fråga. Inget har ändrats, och den "
        + "frågan står kvar. Försök igen när den är besvarad."
    static let declinedText = "Användaren har nyligen tackat nej till detta. Fråga inte igen nu."
    static let unreadableText = "Ändringen är för stor för att visas i en fråga till användaren. Inget har ändrats. "
        + "Dela upp den i mindre delar."

    /// `permanent` is true when the change holds something that undo cannot bring back. Such a change is never
    /// carried out without a yes, whoever asked for it. `asking` is true while a question is open: it is never
    /// replaced, so a request that needs a question of its own is refused. `declined` is true while the user's
    /// latest no to the same suggestion still holds.
    static func decide(initiative: ControlRequest.Initiative, permanent: Bool, autonomy: ControlAutonomy,
                       idle: Double, watching: Bool, presence: Presence, asking: Bool, declined: Bool) -> Decision {
        if let refusal = presence.refusal { return .refuse(refusal) }
        if !permanent, autonomy.permits(initiative, idle: idle, watching: watching) { return .act }
        if asking { return .refuse(waitingText) }
        if initiative == .agent, declined { return .refuse(declinedText) }
        return .ask
    }
}
