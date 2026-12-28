import RepriseCore
import RepriseMac

/// Resolves which layout a recall would use and where that choice came from.
/// Holds values only, so it can be tested without screens or windows.
struct RecallPlacement: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case explicit, display, project, fallback

        var label: String {
            switch self {
            case .explicit: "Vald layout"
            case .display: "Sparad för skärmen"
            case .project: "Arbetsytans layout"
            case .fallback: "Standardlayout"
            }
        }
    }

    let template: ZoneTemplate
    let source: Source

    /// Precedence is explicit request, saved display, project custom, then built-in preset.
    init(project: ProjectBook.Project, display: String?, explicit: ZoneTemplate?) {
        if let explicit {
            template = explicit
            source = .explicit
        } else if let display, let saved = project.options.byDisplay[display] {
            template = saved
            source = .display
        } else if let custom = project.options.custom {
            template = custom
            source = .project
        } else {
            template = .preset(project.layout)
            source = .fallback
        }
    }

    var isExplicit: Bool { source == .explicit }

    /// Keep confirmed resource results visible when the later layout step fails.
    func failure(after status: String, error: any Error) -> String {
        let reason = (error as? Desktop.Problem)?.rawValue ?? "Kontrollera fönstrens lägen."
        return status + "\n\nPlaceringen misslyckades · " + summary + "\n" + reason
    }

    /// An async resource launch may finish after a drag, keyboard action or screen switch.
    struct Context: Equatable, Sendable {
        let drag: UInt64
        let manual: UInt64
        let display: UInt64
        let monitoring: Bool
        let buttonDown: Bool

        func permitsPlacement(after preview: Self, delayed: Bool = true) -> Bool {
            (!delayed || monitoring) && !buttonDown && self == preview
        }
    }

    /// Only arrangement depends on uninterrupted input. Resource choices keep their own approval.
    struct Approval {
        let input: PlacementInput
        let context: Context

        @MainActor
        func arrange(in current: Context, delayed: Bool,
                     unchanged: @MainActor (PlacementInput) -> Bool = { $0.unchanged },
                     perform: (PlacementInput) throws -> String) throws -> String? {
            guard current.permitsPlacement(after: context, delayed: delayed), unchanged(input) else { return nil }
            do { return try perform(input) }
            // A click during window enumeration also skips placement. Preserve partial-write errors.
            catch Desktop.Problem.changed where !unchanged(input) { return nil }
        }
    }

    /// Geometry is always included so that layouts sharing a name stay distinguishable.
    var summary: String {
        var parts = [source.label]
        if template.presetLayout == .thirds { return source.label + " · Tre lika breda kolumner" }
        // A name that only spells out the widths would repeat the geometry.
        if ZoneTemplate.parseWidths(template.name) != template.widths { parts.append(template.name) }
        parts.append(template.widths.map { String($0) }.joined(separator: "/"))
        if template.rows > 1 { parts.append("\(template.rows) rader") }
        return parts.joined(separator: " · ")
    }
}
