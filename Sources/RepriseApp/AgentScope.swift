import Foundation

/// The workspaces that the next handoff may name. Process-local, never saved, and free of
/// desktop access. Each visit starts with the active workspace only.
struct AgentScope {
    enum Problem: String, LocalizedError {
        case changed = "Urvalet av arbetsytor har ändrats. Öppna menyn igen."
        case dialog = "Stäng dialogrutan innan du ändrar vilka arbetsytor som delas."
        case empty = "Minst en arbetsyta måste ingå i underlaget."

        var errorDescription: String? { rawValue }
    }

    /// Identifies the exact selection that a menu or dialog showed.
    struct Ticket: Equatable {
        fileprivate let generation: UInt64
    }

    private(set) var selected: Set<UUID> = []
    private var catalogue: [UUID] = []
    private var active: UUID?
    private var visit: UUID?
    private var generation: UInt64 = 0
    private var issued: Ticket?

    var ticket: Ticket { Ticket(generation: generation) }
    /// False as soon as the selection differs from the one that was copied.
    var hasCurrentHandoff: Bool { issued == ticket }

    /// Resets to the active workspace after a switch or when a selected workspace is gone.
    /// Added workspaces are never selected automatically.
    mutating func sync(projects: [UUID], active: UUID, visit: UUID) {
        catalogue = projects
        guard self.active != active || self.visit != visit || selected.isEmpty
                || !selected.isSubset(of: projects) else { return }
        self.active = active
        self.visit = visit
        selected = [active]
        invalidate()
    }

    /// Any accepted change invalidates the previous handoff, even if it is later reversed.
    mutating func toggle(_ id: UUID, expected: Ticket, dialog: Bool) throws {
        guard !dialog else { throw Problem.dialog }
        guard expected == ticket, catalogue.contains(id) else { throw Problem.changed }
        guard selected != [id] else { throw Problem.empty }
        if selected.remove(id) == nil { selected.insert(id) }
        invalidate()
    }

    func require(_ expected: Ticket) throws {
        guard expected == ticket else { throw Problem.changed }
    }

    mutating func markIssued(_ expected: Ticket) throws {
        try require(expected)
        issued = expected
    }

    private mutating func invalidate() {
        generation &+= 1
        issued = nil
    }

    /// Names must already be in catalogue order.
    static func summary(_ names: [String], total: Int) -> String {
        "Delas (\(names.count) av \(total)): " + names.map(ConfigurationReview.quotedName).joined(separator: ", ")
    }

    static let clipboardNotice = "Underlaget gäller en gång i 15 minuter. Urklippshistorik och andra enheter kan spara texten. Dela den bara med en AI som du litar på."

    static func disclosure(names: [String], total: Int, labels: [String], display: String,
                           notice: String = clipboardNotice) -> String {
        let windows = labels.isEmpty ? "inga" : labels.map(ConfigurationReview.quotedName).joined(separator: ", ")
        let omitted = total - names.count
        return """
        Arbetsytor som delas (\(names.count) av \(total)): \(names.map(ConfigurationReview.quotedName).joined(separator: ", "))
        Fönsteretiketter som delas (\(labels.count)): \(windows)

        För arbetsytorna delas namn och zoner på skärmen \(ConfigurationReview.quotedName(display)). \(omitted == 0 ? "Alla arbetsytor ingår." : "Övriga arbetsytor (\(omitted)) utelämnas.") Appnamn, fönstertitlar, resurser och skärmens namn utelämnas också.

        \(notice)
        """
    }
}
