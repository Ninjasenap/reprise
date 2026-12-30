import AppKit
import Observation
import RepriseCore
import RepriseMac
import SwiftUI

/// What the guide asks of macOS and of the app. Tests replace these, so that no system dialog is shown, no hot key
/// is registered and nothing is read from the real desktop.
@MainActor
struct FirstRunSeams {
    /// The shortcuts as the app holds them now.
    struct Shortcuts: Equatable {
        var settings = ShortcutSettings.defaults
        /// Shortcuts that macOS did not take, by the id of their binding.
        var failures: [UInt32] = []
        /// The saved file cannot be read, so nothing may be saved over it.
        var unreadable = false
    }

    var trusted: () -> Bool = { ManagedWindow.trusted }
    /// Lets macOS show its own request. False when macOS was not asked now, because it has been asked already
    /// since Reprise started.
    var ask: () -> Bool
    var openPrivacy: () -> Void = { PrivacySettings.control.open() }
    var shortcuts: () -> Shortcuts
    /// Registers and saves the whole set, as the settings do.
    var save: (ShortcutSettings) throws -> Void
    var announce: (String) -> Void = { AccessibilityNotification.Announcement($0).post() }
    /// How often the live states are read again while the guide is open.
    var interval: Duration = .seconds(1)

    static func live(_ owner: AppDelegate) -> FirstRunSeams {
        FirstRunSeams(
            // The same request as at an ordinary start, with the same limit of one question for each start.
            ask: { [weak owner] in owner?.access.requestAtLaunch() ?? false },
            shortcuts: { [weak owner] in
                guard let owner else { return Shortcuts() }
                return Shortcuts(settings: owner.shortcutSettings, failures: owner.failures,
                                 unreadable: owner.shortcutLoadFailed)
            },
            save: { [weak owner] in try owner?.saveShortcuts($0) })
    }
}

/// The state of the guide. Every change that it makes goes through the code that the settings use: a workspace
/// is renamed by `SettingsProjects`, and shortcuts are saved by the app delegate.
@MainActor
@Observable
final class FirstRunModel {
    enum Feedback: Equatable {
        case done(String), warning(String), failure(String)

        var text: String {
            switch self {
            case .done(let text), .warning(let text), .failure(let text): text
            }
        }

        /// An outline of its own for each, as in the settings.
        var symbol: String {
            switch self {
            case .done: "checkmark.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .failure: "xmark.octagon.fill"
            }
        }
    }

    struct Workspace: Identifiable, Equatable {
        let id: UUID
        /// The saved name.
        let name: String
    }

    /// How many workspaces the guide offers to name.
    static let named = 3

    @ObservationIgnored let owner: AppDelegate
    @ObservationIgnored private let seams: FirstRunSeams
    @ObservationIgnored private var watch: Task<Void, Never>?
    /// The workspace that was active when the guide opened.
    @ObservationIgnored private let opened: UUID
    /// Closes the window.
    @ObservationIgnored var close: () -> Void = {}
    @ObservationIgnored var stepChanged: (FirstRun.Step) -> Void = { _ in }
    /// Window control has just been given.
    @ObservationIgnored var accessGranted: () -> Void = {}

    private(set) var step = FirstRun.Step.welcome

    /// Window control as macOS reports it now.
    private(set) var granted: Bool
    /// The button for access has been used, so macOS has been asked or its settings have been opened.
    private(set) var asked = false

    private(set) var workspaces: [Workspace] = []
    /// How many workspaces there are in all.
    private(set) var total = 0
    /// Names as typed, for the workspaces whose field has been edited.
    private(set) var drafts: [UUID: String] = [:]
    private(set) var namesFeedback: Feedback?

    /// The modifiers chosen in the guide. Nothing changes before `applyModifiers`.
    private(set) var modifiers: ShortcutSettings.Modifiers
    private(set) var shortcuts: FirstRunSeams.Shortcuts
    private(set) var shortcutFeedback: Feedback?

    private(set) var progress = FirstRun.Progress()
    private(set) var dragModifier = ZoneModifier.shift
    private(set) var linksAutomatically = false

    init(owner: AppDelegate, seams: FirstRunSeams? = nil) {
        self.owner = owner
        let seams = seams ?? .live(owner)
        self.seams = seams
        opened = owner.desktop.active.id
        granted = seams.trusted()
        let saved = seams.shortcuts()
        shortcuts = saved
        modifiers = saved.settings.commonModifiers
        refresh()
    }

    // MARK: Steps

    func next() {
        // Return in a name field leads here, so what was typed is saved first.
        if step == .workspaces, !saveNames() { return }
        guard let next = step.next else { return close() }
        show(next)
    }

    func back() {
        if let previous = step.previous { show(previous) }
    }

    private func show(_ next: FirstRun.Step) {
        step = next
        refresh()
        stepChanged(next)
        seams.announce("\(next.position). \(next.title)")
    }

    // MARK: Live state

    /// Reads the states that can change outside the guide, for as long as its window is open.
    func start() {
        guard watch == nil else { return }
        watch = Task { [weak self] in
            while let interval = self?.seams.interval {
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.refresh()
            }
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
    }

    /// Reads again what the guide shows of the app. Changes nothing outside the guide.
    func refresh() {
        let trusted = seams.trusted()
        if trusted != granted {
            granted = trusted
            if trusted {
                seams.announce(Self.grantedText)
                accessGranted()
            }
        }
        let saved = seams.shortcuts()
        if saved != shortcuts { shortcuts = saved }
        guard let desktop = owner.desktop else { return }
        let listed = desktop.book.projects.prefix(Self.named).map { Workspace(id: $0.id, name: $0.name) }
        if total != desktop.book.projects.count { total = desktop.book.projects.count }
        if listed != workspaces {
            workspaces = listed
            drafts = drafts.filter { draft in listed.contains { $0.id == draft.key } }
        }
        let modifier = desktop.active.options.dragModifier
        if dragModifier != modifier { dragModifier = modifier }
        if linksAutomatically != desktop.linksAutomatically { linksAutomatically = desktop.linksAutomatically }
        // The links are listed only for the step that shows them.
        var seen = progress
        if step == .tryIt {
            seen = FirstRun.Progress(items: desktop.items(refresh: false), active: desktop.active.id,
                                     opened: opened, earlier: progress)
        } else {
            seen.workspace = desktop.active.name
        }
        if seen != progress { progress = seen }
    }

    // MARK: Access

    static let grantedText = "Fönsterstyrning är aktiv."

    var accessState: (symbol: String, text: String) {
        if granted { return (FirstRun.symbol(done: true), Self.grantedText) }
        return asked ? ("hourglass", "Väntar på att du slår på Reprise i Systeminställningar.")
            : (FirstRun.symbol(done: false), "Fönsterstyrning är inte aktiv.")
    }

    /// Nil when nothing is left to ask for.
    var accessButton: String? {
        granted ? nil : asked ? "Öppna Systeminställningar" : "Be macOS om åtkomst"
    }

    /// Only the user's own press leads here. macOS shows its request at most once for each start of Reprise, so a
    /// press after that opens the page where the switch is.
    func requestAccess() {
        guard !seams.trusted() else { return refresh() }
        if !seams.ask() { seams.openPrivacy() }
        asked = true
    }

    // MARK: Names

    func name(of workspace: Workspace) -> String { drafts[workspace.id] ?? workspace.name }

    func setName(_ name: String, of workspace: Workspace) {
        guard name != self.name(of: workspace) else { return }
        drafts[workspace.id] = name
        namesFeedback = nil
    }

    /// The names that differ from the saved ones. A field that was emptied keeps the saved name.
    var pendingNames: [(workspace: Workspace, name: String)] {
        workspaces.compactMap { workspace in
            guard let draft = drafts[workspace.id]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !draft.isEmpty, draft != workspace.name else { return nil }
            return (workspace, draft)
        }
    }

    /// Renames one workspace at a time, each against the list as it is saved at that moment. Returns false when a
    /// name was refused. The names before it are saved by then, and their fields show what is saved.
    @discardableResult
    func saveNames() -> Bool {
        let pending = pendingNames
        guard !pending.isEmpty else {
            drafts = [:]
            return true
        }
        guard !owner.opening, let desktop = owner.desktop else {
            namesFeedback = told(.failure("Inget ändrades. Vänta tills Reprise har öppnat klart och försök igen."))
            return false
        }
        // The app's own texts show the names, also when one of them was refused.
        defer {
            owner.updateLabel()
            refresh()
        }
        for (workspace, name) in pending {
            do {
                _ = try SettingsProjects.apply(.rename(workspace.id, name), to: desktop,
                                               revision: desktop.revision, visit: desktop.visit)
                drafts[workspace.id] = nil
            } catch {
                namesFeedback = told(.failure(Self.nameProblem(error, name: name)))
                return false
            }
        }
        drafts = [:]
        namesFeedback = told(.done(pending.count == 1 ? "Namnet har sparats." : "Namnen har sparats."))
        return true
    }

    static func nameProblem(_ error: any Error, name: String) -> String {
        switch error as? ProjectBook.Failure {
        case .invalidName:
            return "\"\(name)\" är inget giltigt namn. Ange ett namn med högst "
                + "\(ProjectBook.maximumNameLength) tecken."
        case .duplicateName:
            return "Det finns redan en arbetsyta som heter \"\(name)\". Välj ett annat namn."
        default:
            break
        }
        if let problem = error as? Desktop.Problem, problem != .changed { return problem.rawValue }
        return "Namnet \"\(name)\" kunde inte sparas. Försök igen, eller byt namn under Inställningar, "
            + "fliken Arbetsytor."
    }

    // MARK: Shortcuts

    /// macOS registers a shortcut that another app already holds without an error, so the guide cannot see a clash.
    static let clashNote = "macOS säger inte till om en annan app redan använder samma tangenter, så Reprise kan "
        + "inte se en sådan krock. Prova därför kortkommandona i nästa steg."

    func choose(_ value: ShortcutSettings.Modifiers) {
        guard value != modifiers else { return }
        modifiers = value
        shortcutFeedback = nil
    }

    /// What `applyModifiers` would save, or nil when every shortcut that can take the chosen modifiers has them.
    var proposedShortcuts: ShortcutSettings.Bulk? {
        let bulk = shortcuts.settings.settingModifiers(modifiers)
        return bulk.settings == shortcuts.settings ? nil : bulk
    }

    /// Such as "Nu använder 15 av 16 kortkommandon Hyper."
    var shortcutSummary: String {
        let choices = shortcuts.settings.choices, common = shortcuts.settings.commonModifiers
        let count = choices.filter { $0.modifiers == common }.count
        return "Nu använder \(count) av \(choices.count) kortkommandon \(common.label)."
    }

    /// Changes the shortcuts, and only on the user's own press.
    func applyModifiers() {
        // Read again, since the settings may have saved other shortcuts meanwhile.
        refresh()
        guard !shortcuts.unreadable, let bulk = proposedShortcuts else { return }
        do {
            try seams.save(bulk.settings)
            refresh()
            let summary = ShortcutSettings.summary(of: bulk, modifiers: modifiers)
            shortcutFeedback = told(shortcuts.failures.isEmpty ? .done(summary) : .warning(
                summary + " Alla kunde inte aktiveras. Se Inställningar, fliken Kortkommandon."))
        } catch {
            refresh()
            // Only the app's own errors carry a text that is written for the user.
            let known = error is ShortcutSettings.Problem || error is ShortcutStore.Failure
            shortcutFeedback = told(.failure(known ? error.localizedDescription
                : "Kortkommandona kunde inte sparas. Försök igen under Inställningar, fliken Kortkommandon."))
        }
    }

    /// The whole name of a shortcut as it is saved now, such as "Hyper + W". Nil when macOS did not take it.
    func shortcut(_ id: UInt32) -> String? {
        guard !shortcuts.failures.contains(id), let bindings = try? shortcuts.settings.bindings() else { return nil }
        return bindings.first { $0.id == id }?.name
    }

    // MARK: Trying

    static let menuName = "Reprise-menyn i menyraden"

    /// Link a window. Says the truth about a window that is linked already, since automatic linking is on from
    /// the start.
    var tryLink: String {
        let how = shortcut(7).map { "tryck \($0)" } ?? "välj Koppla eller lossa fönster i \(Self.menuName)"
        var text = "Klicka i ett fönster i en annan app och \(how). Fönstret hör sedan till den aktiva "
            + "arbetsytan. Är det redan kopplat säger Reprise det, och ett andra tryck inom tre sekunder lossar "
            + "det och minimerar det."
        if linksAutomatically {
            text += " Koppla fönster automatiskt är på, så ett fönster som du tar fram kopplas också av sig självt "
                + "när det har legat främst en stund."
        }
        return text
    }

    /// Switch workspace. Says what happens to windows that are linked nowhere, since that is what surprises.
    var trySwitch: String {
        // The dial has two shortcuts, and both are named so that the shorter one is found.
        let dial = [2, 9].compactMap { shortcut($0) }.joined(separator: " eller ")
        var text = "Öppna Krans med \(dial.isEmpty ? "Visa Krans i \(Self.menuName)" : dial). Välj en annan "
            + "arbetsyta med piltangenterna och tryck Retur. "
        text += linksAutomatically
            ? "Fönster som inte hör dit läggs undan, också de som inte är kopplade någonstans, utom i Finder. "
                + "Inget stängs, och ett okopplat fönster tar du fram igen från Dock."
            : "Fönster som bara är kopplade till andra arbetsytor läggs undan. Inget stängs."
        if let back = shortcut(15) { text += " \(back) tar dig tillbaka." }
        return text
    }

    /// Drag to a zone, in the words of the setting itself, and the way without a mouse.
    var tryZone: String {
        var text = dragModifier == .disabled
            ? "Zoner vid dragning är av för \(progress.workspace). Slå på dem under Inställningar, fliken Layout."
            : dragModifier.guidance + " Zonerna visas så länge du håller tangenten."
        if let picker = shortcut(14) {
            text += " Utan mus: \(picker) visar zonerna, en siffra väljer zon och Retur placerar fönstret."
        }
        return text + " Ett kopplat fönster kommer tillbaka till sin zon när du byter hit igen."
    }

    private func told(_ value: Feedback) -> Feedback {
        seams.announce(value.text)
        return value
    }
}
