import AppKit
import RepriseCore
import SwiftUI

enum SettingsProjectAction: Equatable, Sendable {
    case create(String)
    case rename(UUID, String)
    case remove(UUID)
    /// Nil is automatic.
    case icon(UUID, String?)
}

@MainActor
enum SettingsProjects {
    static let minimum = 2
    static var maximum: Int { ProjectBook.maximumProjects }

    enum Problem: String, LocalizedError {
        case minimum = "Minst två arbetsytor behöver finnas kvar."
        case maximum = "Du har redan så många arbetsytor som får plats."
        var errorDescription: String? { rawValue }
    }

    /// Why nothing more can be created, shown beside the controls that are then turned off.
    static var fullNote: String {
        "Du har \(maximum) av \(maximum) arbetsytor, och fler får inte plats. Ta bort en för att kunna skapa en ny."
    }

    /// Apply one explicit action against the exact state the user reviewed.
    /// Returns false only when an active workspace was removed but focus failed.
    static func apply(
        _ action: SettingsProjectAction,
        to desktop: Desktop,
        revision: Int64,
        visit: UUID
    ) throws -> Bool {
        try check(desktop, revision: revision, visit: visit)
        try desktop.confirmCatalogue()
        try check(desktop, revision: revision, visit: visit)

        let count = desktop.book.projects.count
        switch action {
        case .create(let name):
            guard count < maximum else { throw Problem.maximum }
            try desktop.edit { _ = try $0.create(name) }
            return true
        case .rename(let id, let name):
            try desktop.edit { try $0.rename(id, to: name) }
            return true
        case .icon(let id, let symbol):
            guard var options = desktop.book.projects.first(where: { $0.id == id })?.options else {
                throw Desktop.Problem.changed
            }
            options.icon = symbol
            try desktop.edit { try $0.setOptions(options, for: id) }
            return true
        case .remove(let id):
            guard desktop.book.projects.contains(where: { $0.id == id }) else {
                throw Desktop.Problem.changed
            }
            guard count > minimum else { throw Problem.minimum }
            if desktop.active.id == id {
                return try desktop.removeActive(expected: id)
            }
            try desktop.edit { try $0.remove(id) }
            return true
        }
    }

    private static func check(
        _ desktop: Desktop,
        revision: Int64,
        visit: UUID
    ) throws {
        guard desktop.revision == revision, desktop.visit == visit else {
            throw Desktop.Problem.changed
        }
    }
}

/// The catalogue as shown to the user, with the tokens needed to reject stale actions.
@MainActor
private struct WorkspaceSnapshot {
    let projects: [ProjectBook.Project]
    let active: UUID
    let revision: Int64
    let visit: UUID

    static func capture(_ owner: AppDelegate) -> WorkspaceSnapshot? {
        let current: Desktop? = owner.desktop
        guard let desktop = current else { return nil }
        return WorkspaceSnapshot(
            projects: desktop.book.projects,
            active: desktop.book.active,
            revision: desktop.revision,
            visit: desktop.visit
        )
    }

    func matches(_ desktop: Desktop) -> Bool {
        desktop.revision == revision && desktop.visit == visit
    }
}

private struct WorkspaceNotice {
    let text: String
    let isProblem: Bool

    var symbol: String {
        isProblem ? "exclamationmark.triangle.fill" : "checkmark.circle"
    }
}

@MainActor
struct SettingsWorkspaceTab: View {
    private let owner: AppDelegate
    private let model: SettingsModel
    @State private var snapshot: WorkspaceSnapshot?
    @State private var newName = ""
    @State private var editing: UUID?
    @State private var editedName = ""
    /// The workspace whose icon is being chosen.
    @State private var choosing: UUID?
    @State private var notice: WorkspaceNotice?

    init(owner: AppDelegate, model: SettingsModel) {
        self.owner = owner
        self.model = model
        _snapshot = State(initialValue: WorkspaceSnapshot.capture(owner))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let snapshot {
                header(snapshot)
                List(snapshot.projects) { project in
                    // Borderless buttons keep a List row click from triggering every button.
                    row(project, in: snapshot)
                        .buttonStyle(.borderless)
                        .padding(.vertical, 4)
                }
                .listStyle(.inset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                createRow(snapshot)
                resourcesRow(snapshot)
            } else {
                Label(
                    "Arbetsytorna är inte tillgängliga just nu.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                Spacer()
            }
            if let notice {
                Label(notice.text, systemImage: notice.symbol)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(
                        notice.isProblem ? "Fel: \(notice.text)" : notice.text
                    )
            }
        }
        .padding(20)
        .onAppear { refresh() }
        .onChange(of: model.pass) { refresh() }
    }

    private func header(_ snapshot: WorkspaceSnapshot) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Arbetsytor")
                    .font(.headline)
                Text("Skapa, byt namn på eller ta bort arbetsytor. Klicka på ikonen för att byta den.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(snapshot.projects.count) av \(SettingsProjects.maximum)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .help(
                    "Du kan ha \(SettingsProjects.minimum) till "
                        + "\(SettingsProjects.maximum) arbetsytor."
                )
        }
    }

    @ViewBuilder
    private func row(
        _ project: ProjectBook.Project,
        in snapshot: WorkspaceSnapshot
    ) -> some View {
        HStack(spacing: 10) {
            iconButton(project, in: snapshot)
            if editing == project.id {
                TextField("Namn på arbetsytan", text: $editedName)
                    .textFieldStyle(.roundedBorder)
                Button("Spara") { rename(project, from: snapshot) }
                    .disabled(isBlank(editedName) || editedName == project.name)
                Button("Avbryt") { stopEditing() }
            } else {
                Text(project.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if project.id == snapshot.active {
                    Label("Aktiv", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                }
                Spacer()
                Button("Byt namn") { startEditing(project) }
                    .accessibilityLabel("Byt namn på \(project.name)")
                Button("Ta bort…", role: .destructive) {
                    remove(project, from: snapshot)
                }
                .disabled(snapshot.projects.count <= SettingsProjects.minimum)
                .help(snapshot.projects.count <= SettingsProjects.minimum ? SettingsProjects.Problem.minimum.rawValue : "")
                .accessibilityLabel("Ta bort \(project.name)")
            }
        }
    }

    /// The name as it would be saved, also while it is being typed.
    private func shownName(_ project: ProjectBook.Project) -> String {
        editing == project.id && !isBlank(editedName) ? editedName : project.name
    }

    private func iconButton(_ project: ProjectBook.Project, in snapshot: WorkspaceSnapshot) -> some View {
        let name = shownName(project), chosen = project.options.icon
        let symbol = WorkspaceIcon.symbol(for: name, chosen: chosen, stored: project.symbol)
        return Button { choosing = choosing == project.id ? nil : project.id } label: {
            Image(systemName: symbol).font(.system(size: 16)).frame(width: 30, height: 26)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        }
        .help("Byt ikon")
        .accessibilityLabel("Byt ikon för \(project.name)")
        .accessibilityValue(WorkspaceIcon.choice(symbol)?.name ?? "Standard")
        .popover(isPresented: Binding(get: { choosing == project.id },
                                      set: { if !$0, choosing == project.id { choosing = nil } }),
                 arrowEdge: .trailing) {
            WorkspaceIconPicker(automatic: WorkspaceIcon.symbol(for: name, chosen: nil, stored: project.symbol),
                                chosen: chosen) { choice in
                perform(.icon(project.id, choice), from: snapshot,
                        success: choice == nil ? "Ikonen följer namnet." : "Ikonen har ändrats.")
            }
        }
    }

    private func createRow(_ snapshot: WorkspaceSnapshot) -> some View {
        let isFull = snapshot.projects.count >= SettingsProjects.maximum
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                // What the name would give. Without a match, one that is free is used.
                Image(systemName: WorkspaceIcon.automatic(for: newName) ?? "square.dashed").font(.system(size: 16))
                    .frame(width: 30, height: 26)
                    .foregroundStyle(WorkspaceIcon.automatic(for: newName) == nil ? .secondary : .primary)
                    .accessibilityHidden(true)
                TextField("Namn på ny arbetsyta", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .disabled(isFull)
                Button {
                    create(from: snapshot)
                } label: {
                    Label("Skapa arbetsyta", systemImage: "plus")
                }
                .disabled(isFull || isBlank(newName))
            }
            // A row that is turned off says why.
            if isFull {
                Label(SettingsProjects.fullNote, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Opens the editor that is titled `ResourcesEditor.title`.
    static let resourcesButton = ResourcesEditor.title + "…"
    static let unconfirmedCatalogue = "Den sparade listan över arbetsytor kunde inte bekräftas. "
        + "Starta om Reprise och försök igen."

    /// The editor can lead to another workspace, so it opens once the settings are closed.
    private func resourcesRow(_ snapshot: WorkspaceSnapshot) -> some View {
        let name = snapshot.projects.first { $0.id == snapshot.active }?.name ?? ""
        return HStack(spacing: 10) {
            Text("Dokument och länkar som hör till \(name), den aktiva arbetsytan.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(Self.resourcesButton) { model.leave { try $0.editResources() } }
                .help("Stänger inställningarna och öppnar listan.")
        }
    }

    private func isBlank(_ name: String) -> Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func startEditing(_ project: ProjectBook.Project) {
        editing = project.id
        editedName = project.name
        notice = nil
    }

    private func stopEditing() {
        editing = nil
        editedName = ""
    }

    private func create(from captured: WorkspaceSnapshot) {
        if perform(
            .create(newName),
            from: captured,
            success: "Arbetsytan har skapats."
        ) {
            newName = ""
        }
    }

    private func rename(
        _ project: ProjectBook.Project,
        from captured: WorkspaceSnapshot
    ) {
        if perform(
            .rename(project.id, editedName),
            from: captured,
            success: "Namnet har ändrats."
        ) {
            stopEditing()
        }
    }

    private func remove(
        _ project: ProjectBook.Project,
        from captured: WorkspaceSnapshot
    ) {
        // Reject stale state before asking, then let perform check again after consent.
        guard readyDesktop(for: captured) != nil else { return }
        let isActive = project.id == captured.active
        guard confirmRemoval(of: project, isActive: isActive) else { return }
        let success = isActive
            ? "Arbetsytan har tagits bort och Reprise har bytt arbetsyta."
            : "Arbetsytan har tagits bort."
        perform(.remove(project.id), from: captured, success: success)
    }

    private func confirmRemoval(
        of project: ProjectBook.Project,
        isActive: Bool
    ) -> Bool {
        var paragraphs = [
            "Arbetsytans sparade layouter, resurser och inlärda historik "
                + "försvinner. Filer och webbläsarprofiler blir kvar på datorn.",
            "Kopplade fönster behöver kopplas loss först."
        ]
        if isActive {
            paragraphs.append(
                "Arbetsytan är aktiv. Reprise byter därför till en annan "
                    + "arbetsyta. Om fönsterfokus inte kan flyttas får du veta det."
            )
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Ta bort \(project.name)?"
        alert.informativeText = paragraphs.joined(separator: "\n\n")
        let cancel = alert.addButton(withTitle: "Avbryt")
        let approve = alert.addButton(withTitle: "Ta bort")
        approve.hasDestructiveAction = true
        // Layout assigns default keys, so override them afterwards.
        alert.layout()
        // Escape cancels. Neither button responds to Return by default.
        cancel.keyEquivalent = "\u{1b}"
        approve.keyEquivalent = ""
        alert.window.defaultButtonCell = nil
        alert.window.initialFirstResponder = cancel
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func readyDesktop(for captured: WorkspaceSnapshot) -> Desktop? {
        guard !owner.opening else {
            report("Vänta tills Reprise har öppnat klart och försök igen.")
            return nil
        }
        let current: Desktop? = owner.desktop
        guard let desktop = current else {
            refresh()
            report("Arbetsytorna är inte tillgängliga just nu.")
            return nil
        }
        guard captured.matches(desktop) else {
            refresh()
            report("Arbetsytorna har ändrats. Granska listan och försök igen.")
            return nil
        }
        return desktop
    }

    @discardableResult
    private func perform(
        _ action: SettingsProjectAction,
        from captured: WorkspaceSnapshot,
        success: String
    ) -> Bool {
        guard let desktop = readyDesktop(for: captured) else { return false }
        // A failed action can still adopt a newer catalogue, so always refresh.
        defer {
            owner.updateLabel()
            refresh()
        }
        do {
            let focused = try SettingsProjects.apply(
                action,
                to: desktop,
                revision: captured.revision,
                visit: captured.visit
            )
            if focused {
                notice = WorkspaceNotice(text: success, isProblem: false)
            } else {
                report("Arbetsytan har tagits bort, men fönsterfokus kunde "
                    + "inte flyttas. Välj ett fönster manuellt.")
            }
            return true
        } catch {
            if let problem = error as? Desktop.Problem,
               problem == .changed,
               captured.matches(desktop) {
                // Memory is unchanged, so the saved catalogue could not be confirmed.
                report(Self.unconfirmedCatalogue)
            } else {
                report(message(for: error))
            }
            return false
        }
    }

    private func refresh() {
        snapshot = WorkspaceSnapshot.capture(owner)
        if let editing,
           snapshot?.projects.contains(where: { $0.id == editing }) != true {
            stopEditing()
        }
    }

    private func report(_ text: String) {
        notice = WorkspaceNotice(text: text, isProblem: true)
    }

    private func message(for error: any Error) -> String {
        let fallback = "Ändringen kunde inte genomföras. Försök igen."
        if let failure = error as? ProjectBook.Failure {
            switch failure {
            case .invalidName:
                return "Ange ett giltigt namn med högst "
                    + "\(ProjectBook.maximumNameLength) tecken."
            case .duplicateName:
                return "Det finns redan en arbetsyta med det namnet."
            case .full:
                return SettingsProjects.Problem.maximum.rawValue
            case .empty:
                return SettingsProjects.Problem.minimum.rawValue
            case .unknownProject:
                return "Arbetsytan finns inte längre. Granska listan."
            case .invalidCatalog, .invalidLocation:
                return fallback
            }
        }
        if let problem = error as? Desktop.Problem {
            return problem.rawValue
        }
        if let problem = error as? SettingsProjects.Problem {
            return problem.rawValue
        }
        return fallback
    }
}
