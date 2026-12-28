import AppKit
import RepriseCore
import RepriseMac

@MainActor
protocol MenuSnapshotWindow: AnyObject {
    var appName: String { get }
    var applicationEnded: Bool { get }
    var closed: Bool { get }
}

extension ManagedWindow: MenuSnapshotWindow {}

extension WindowGroup {
    func pruneClosed(where closed: (Handle) -> Bool) {
        for window in all where closed(window) { detach(window) }
    }
}

extension WindowGroup where Handle: MenuSnapshotWindow {
    /// One closure check per handle, even for pins shared across workspaces.
    /// Read the catalogue after the potentially blocking checks, as in the dial.
    func menuSnapshot(
        book catalogue: @autoclosure () -> ProjectBook, display: String?, refresh: Bool, includeLocal: Bool = true
    ) -> (items: [DialItem], windows: [(handle: Handle, label: String)]) {
        if refresh { pruneClosed { $0.closed } }
        let book = catalogue()
        var windows: [(handle: Handle, label: String)] = []
        let items = book.projects.map { project in
            let apps = visibleWindows(in: project.id).compactMap { window -> String? in
                guard refresh || !window.applicationEnded else { return nil }
                let name = window.appName
                // A window is never both pinned and shared.
                let mark: String? = isPinned(window) ? "Fäst" : shares(of: window).isEmpty ? nil : "Delat"
                if refresh && includeLocal && project.id == book.active {
                    windows.append((window, "\(windows.count + 1). \(name)" + (mark.map { " · " + $0 } ?? "")))
                }
                return (mark.map { $0 + " · " } ?? "") + name
            }
            return DialItem(project: project, apps: apps, display: display, snapshot: !refresh)
        }
        return (items, windows)
    }
}

/// Live handles are deliberately process-local. Only project metadata goes to disk.
@MainActor
final class Desktop {
    typealias Window = ManagedWindow

    private let group = WindowGroup<Window>()
    private let visibility = WorkspaceVisibility<Window>()
    private(set) var lastSwitch: SwitchReport?
    /// The latest switch succeeded, but a chosen zone for a shared window was not confirmed.
    private(set) var sharedPlacementFailed = false
    let browser = ProjectBrowser()
    private let store: ProjectStore
    private(set) var revision: Int64
    private var undoProposal: (book: ProjectBook, revision: Int64)?
    var canUndoConfiguration: Bool { undoProposal?.revision == revision }
    private(set) var book: ProjectBook {
        didSet {
            let remaining = Set(book.projects.map(\.id))
            positions = positions.filter { remaining.contains($0.key) }
        }
    }
    private let placements = PlacementHistory<Window>()
    // Opaque role IDs and geometry live only for this process and project.
    private var positions: [UUID: SessionArrangement] = [:]
    private(set) var visit = UUID()
    private(set) var manualGeneration: UInt64 = 0
    private var history: [UUID] = []
    /// Lowercased bundle identifiers by owner workspace. Lives only for this run.
    private var removedLinks: [UUID: Set<String>] = [:]
    private let autoLink: AutoLink
    private let pendingLinks = AutoLinkPending<Window>()
    /// Receives the outcome of a save that continues after the command that started it has returned.
    var linkNotice: (@MainActor (String) -> Void)?
    var canUndo: Bool { placements.canUndo }
    var active: ProjectBook.Project { book.projects.first { $0.id == book.active }! }

    enum Problem: String, LocalizedError {
        case noWindow = "Välj först ett vanligt fönster i en annan app."
        case pinned = "Lossa fästet på fönstrets ursprungliga arbetsyta först."
        case pinnedEverywhere = "Fönstret är fäst och visas redan på alla arbetsytor. Lossa fästet på fönstrets ursprungliga arbetsyta om du vill välja arbetsytor."
        case notVisible = "Reprise kunde inte bekräfta att fönstret visas. Visa fönstret och försök igen. Hjälper det inte, byt arbetsyta och försök igen."
        case shared = "Sluta dela fönstret med andra arbetsytor först."
        case dedicated = "Fönstret är reserverat för en arbetsyta och kan inte delas."
        case consent = "Aktivera inlärning manuellt på arbetsytan."
        case wrongOwner = "Det fönstret hör till en annan arbetsyta."
        case savedDocument = "En arbetsyta har redan sparat den sökvägen. Välj ett annat filnamn."
        case alreadyLinked = "Dokumentet är redan kopplat. Du kan välja det under Fönster här."
        case protectedProfile = "Projektets Edge-profil hör till sin egen arbetsyta."
        case possibleProfile = "Det kan vara en arbetsytas Edge-profil. Byt till rätt arbetsyta och använd Återkoppla Edge-fönstret. Om profilen är låst av en annan instans behöver du kontrollera den först."
        case inUse = "Koppla loss arbetsytans fönster och sluta dela fönster med den innan du tar bort den."
        case incomplete = "Några fönster kunde inte återställas. Kontrollera Dock."
        case unsupported = "Appen kunde inte bekräfta placeringen. Reprise försökte återställa den."
        case noGroup = "Koppla först ett fönster på den här skärmen med Hyper + W."
        case noPositions = "Koppla minst ett synligt fönster som inte är fäst på alla arbetsytor."
        case positionScreen = "Varje fönster behöver rymmas helt på en skärm. Vid återställning behöver du samma skärmar med lika stor tillgänglig yta som när du sparade."
        case positionMembers = "De synliga, kopplade fönstren har ändrats. Visa samma fönster igen eller spara nya lägen."
        case partialPlacement = "Alla fönsterlägen kunde inte återställas. Kontrollera fönstren. Reprise hoppar över fönster som har flyttats sedan placeringen."
        case retryPlacement = "Alla fönsterlägen kunde inte återställas. Välj Ångra placering i menyn för att försöka igen med de fönster som återstår."
        case noPermission = "Fönsterstyrning saknar åtkomst. Öppna Reprises meny för mer information."
        case externalEdit = "Projektlistan har ändrats av en annan instans. Reprise har läst in den sparade versionen. Granska den innan du fortsätter."
        case restart = "Projektlistan har ändrats. Visa alla minimerade projektfönster och starta om Reprise för att läsa in ändringen utan att blanda fönster."
        case clipboard = "Det gick inte att kopiera underlaget."
        case invalidProposal = "Förslaget är ogiltigt eller ändrar inget. Kontrollera namn, layout och format."
        case staleProposal = "Förslaget gäller en äldre version. Kopiera ett nytt underlag och försök igen."
        case activeRemoval = "Byt först till en annan arbetsyta om du vill ta bort den aktiva."
        case changed = "Arbetsytan har ändrats. Försök igen."
        case displayChanged = "Skärmen eller dess tillgängliga yta har ändrats. Öppna menyn på nytt och granska förslaget igen."
        var errorDescription: String? { rawValue }
    }

    let linkDirectory: URL
    init(directory: URL) throws {
        linkDirectory = directory
        store = ProjectStore(directory: directory)
        autoLink = AutoLink(store: DurableStore(directory: directory))
        let initial = try store.loadOrMigrate(names: ["Atlas", "Studio", "Analys", "Skriva", "Kod", "Arkiv"])
        book = initial.book
        revision = initial.revision
    }

    /// Detect another instance changing or retiring the project during a local review.
    /// Do not silently adopt a different catalogue when live handles may exist.
    func confirmCatalogue() throws {
        guard let stored = try? store.reload(), stored.revision == revision,
              stored.book == book else { throw Problem.changed }
    }

    private func persist(_ next: ProjectBook) throws {
        guard next != book else { return }
        do {
            revision = try store.save(next, expected: revision)
        } catch {
            // A post-commit check can also fail. Never retry a write on an ambiguous result.
            guard let disk = try? store.reload(), disk.revision != revision || disk.book != book else { throw error }
            undoProposal = nil
            guard group.all.isEmpty else { throw Problem.restart }
            book = disk.book
            revision = disk.revision
            throw Problem.externalEdit
        }
        book = next
        undoProposal = nil
    }

    // Configuration changes have no authority to switch workspaces or disconnect live handles.
    private func validateConfiguration(_ next: ProjectBook) throws {
        guard next.active == book.active else { throw Problem.activeRemoval }
        for item in book.projects where !next.projects.contains(where: { $0.id == item.id }) {
            guard group.members(in: item.id).isEmpty else { throw Problem.inUse }
        }
    }

    func previewConfiguration(_ data: Data, only project: UUID? = nil,
                              currentDisplay: UUID? = nil) throws -> ConfigurationProposal {
        if let project, project != book.active { throw Problem.changed }
        let proposal: ConfigurationProposal
        do {
            if let project {
                proposal = try ConfigurationProposal.preview(data, in: book, revision: revision,
                                                             only: project, currentDisplay: currentDisplay)
            } else {
                proposal = try ConfigurationProposal.preview(data, in: book, revision: revision,
                                                             currentDisplay: currentDisplay)
            }
        } catch ConfigurationProposal.Failure.stale { throw Problem.staleProposal }
        catch { throw Problem.invalidProposal }
        try validateConfiguration(proposal.after)
        return proposal
    }

    func applyConfiguration(_ proposal: ConfigurationProposal, verifiedDisplay: UUID? = nil) throws {
        guard proposal.boundDisplay == nil || proposal.boundDisplay == verifiedDisplay else {
            throw Problem.displayChanged
        }
        guard proposal.revision == revision, proposal.before == book else { throw Problem.staleProposal }
        try validateConfiguration(proposal.after)
        for item in proposal.after.projects where item.options.learning {
            guard book.projects.first(where: { $0.id == item.id })?.options.learning == true else { throw Problem.consent }
        }
        var restored = proposal.before
        for item in proposal.before.projects where item.options.learning &&
            proposal.after.projects.first(where: { $0.id == item.id })?.options.learning != true {
            var options = item.options
            options.learning = false
            try restored.setOptions(options, for: item.id)
        }
        try persist(proposal.after)
        undoProposal = restored == book ? nil : (restored, revision)
    }

    func previewUndo() throws -> ProjectBook {
        guard let prior = undoProposal, prior.revision == revision else { throw Problem.staleProposal }
        try validateConfiguration(prior.book)
        return prior.book
    }

    func undoConfiguration(expected: Int64) throws {
        guard revision == expected else { throw Problem.staleProposal }
        try persist(previewUndo())
    }

    func edit(_ body: (inout ProjectBook) throws -> Void) throws {
        var next = book
        try body(&next)
        try validateConfiguration(next)
        try persist(next)
    }

    func configure(_ id: UUID, _ change: (inout ProjectOptions) throws -> Void) throws {
        guard id == active.id else { throw Problem.changed }
        var options = active.options
        try change(&options)
        try edit { try $0.setOptions(options, for: id) }
    }

    func removeActive(expected: UUID) throws -> Bool {
        guard book.active == expected else { throw Problem.changed }
        return try transition(book, removing: expected)
    }

    private func prune() {
        group.pruneClosed { $0.closed }
    }

    func items(display: String? = nil, refresh: Bool = true) -> [DialItem] {
        group.menuSnapshot(book: book, display: display, refresh: refresh, includeLocal: false).items
    }

    func menuSnapshot(
        display: String?, refresh: Bool
    ) -> (items: [DialItem], windows: [(handle: Window, label: String)]) {
        group.menuSnapshot(book: book, display: display, refresh: refresh)
    }

    private func canonical(_ window: Window) -> Window {
        group.all.first { $0 === window || $0.same(as: window) } ?? window
    }

    func allowed(_ window: Window) -> Bool {
        if let source = browser.sessionOwner(of: window), source != book.active { return false }
        let current = canonical(window)
        guard group.owner(of: current) != nil else { return true }
        return group.isMember(current, of: book.active) || group.isPinned(current)
    }

    func front() throws -> Window {
        guard Window.trusted else { throw Problem.noPermission }
        guard let app = NSWorkspace.shared.frontmostApplication else { throw Problem.noWindow }
        return try front(in: app)
    }

    private func front(in app: NSRunningApplication) throws -> Window {
        let current = canonical(try Window.focused(in: app))
        guard current.stillFocused() else { throw Problem.noWindow }
        return current
    }

    func rememberFocus() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        let original = visit
        group.rememberFocus(in: book.active, belongs: { $0.belongs(to: app) }, focused: {
            guard Window.trusted, NSWorkspace.shared.frontmostApplication?.isEqual(app) == true,
                  let handle = try? self.front(in: app), self.visit == original else { return nil }
            return handle
        })
    }

    /// Resolve the keyboard dial and update focus order in this event only.
    func dialScreen() -> NSScreen? {
        func fallback() -> NSScreen? { NSScreen.main ?? NSScreen.screens.first }
        guard Window.trusted, let app = NSWorkspace.shared.frontmostApplication else { return fallback() }
        let original = visit
        return group.focusedDisplay(in: book.active, candidate: {
            guard let window = try? Window.focused(in: app) else { return nil }
            return self.canonical(window)
        }, display: { window in
            (try? window.frame()).flatMap { self.screen(for: $0) }
        }, verified: { window in
            window.stillFocused() && window.belongs(to: app) && self.visit == original
        }, fallback: fallback)
    }

    func needsProfileReview(_ window: Window) -> Bool {
        group.owner(of: canonical(window)) == nil && browser.needsProfileCheck(window)
    }

    /// A first link and a further workspace both widen where an ordinary Edge window appears.
    func needsBindingConsent(_ window: Window) -> Bool {
        guard browser.needsProfileCheck(window) else { return false }
        switch try? Self.linkAction(for: canonical(window), in: book.active, group: group) {
        case .link, .join: return true
        case .unlink, .leave, nil: return false
        }
    }

    /// Counts shared and isolated project windows. A window that cannot be read counts as present.
    func hasLinkedEdgeWindow(in project: UUID) -> Bool {
        group.members(in: project).contains { browser.isEdge($0) && !$0.closed }
    }

    func toggleBinding(_ captured: Window, allowProfileCheck: Bool = false) throws -> String {
        manualGeneration &+= 1
        prune()
        let current = canonical(captured)
        guard current.stillFocused() else { throw Problem.noWindow }
        switch try Self.linkAction(for: current, in: book.active, group: group) {
        case .link: break
        case .join: return try joinSharing(current, allowProfileCheck: allowProfileCheck)
        case .leave: return try leaveSharing(current)
        case .unlink:
            let owner = book.active
            let shares = group.shares(of: current)
            let shared = book.projects.filter { shares.contains($0.id) }.map(\.name)
            pendingLinks.cancel {
                $0 === current || ($0.sameApplication(as: current) && group.owner(of: $0) == owner)
            }
            group.detach(current)
            noteRemoval(of: current, from: owner)
            placements.remove { $0.same(as: current) }
            let removed = try forgetSavedLinks(of: current, owner: owner)
            return Self.unlinkedMessage(app: current.appName, owner: active.name, shared: shared, removed: removed)
        }
        if let source = browser.sessionOwner(of: current), source != book.active { throw Problem.protectedProfile }
        if browser.needsProfileCheck(current) {
            guard allowProfileCheck else { throw Problem.possibleProfile }
            try confirmCatalogue()
            guard browser.permitsOrdinaryBinding(current, projects: book.projects.map(\.id)) else {
                throw Problem.possibleProfile
            }
            guard current.stillFocused() else { throw Problem.noWindow }
        }
        return try linkHere(current)
    }

    /// Joins the app's saved rule if no other window of the app is linked. Otherwise the active workspace
    /// becomes the owner. Every profile and focus check has already passed.
    private func linkHere(_ window: Window) throws -> String {
        let here = book.active
        let note: String
        do {
            if let app = process(of: window), let id = app.bundleIdentifier, LinkPolicy.allows(id),
               app.bundleURL.map(LinkPolicy.isStandardLocation) == true,
               let rule = try autoLink.adoptable(
                   id, linked: group.all.contains { !$0.closed && sameApp($0, window) },
                   known: Set(book.projects.map(\.id)), removed: { self.wasRemoved(id, from: $0) }) {
                let plan = RestoreRules.joining(rule, active: here, known: Set(book.projects.map(\.id)))
                let start = (visit: visit, generation: manualGeneration)
                if !plan.shares.isEmpty { try requireShareable(window) }
                guard window.stillFocused() else { throw Problem.noWindow }
                guard visit == start.visit, manualGeneration == start.generation else { throw Problem.changed }
                try Self.adopt(window, plan: plan, owner: rule.app.workspace, active: here, group: group)
                return "\(window.appName) är nu kopplat till \(memberNames(of: window)). "
                    + startSavingLink(of: window)
            }
            note = ""
        } catch Problem.dedicated {
            // The window shows a workspace's own document and must not appear anywhere else.
            group.bind(window, to: here)
            return "\(window.appName) tillhör nu \(active.name). Gäller tills Reprise avslutas. "
                + "Fönstret visar en arbetsytas sparade dokument, så appens sparade delning används inte."
        } catch let failure as DurableFailure {
            note = " " + failure.localizedDescription
        }
        group.bind(window, to: here)
        return "\(window.appName) tillhör nu \(active.name). " + (note.isEmpty ? startSavingLink(of: window)
            : "Kopplingen sparades inte." + note)
    }

    /// Links an unlinked window with the sharing of a saved rule. A failure leaves no partial link.
    static func adopt<Handle: AnyObject>(
        _ handle: Handle, plan: RestoreRules.Plan, owner: UUID, active: UUID, group: WindowGroup<Handle>
    ) throws {
        try recover(handle, plan: plan, owner: owner, active: active, group: group)
        // The user is looking at the window, so it comes first here.
        group.touch(handle, in: active)
    }

    func pinCandidate(for current: Window?) -> (window: Window, pinned: Bool)? {
        guard let current, group.owner(of: current) == book.active,
              browser.sessionOwner(of: current) == nil else { return nil }
        return (current, group.isPinned(current))
    }

    /// Metadata only. File lookup is separately approved and signature-checked.
    func canRememberWord(_ window: Window) -> Bool {
        window.isWordCandidate && !window.applicationEnded && group.unowned(window)
            && group.shares(of: window).isEmpty
            && pinCandidate(for: window)?.pinned == false
    }

    func togglePin(_ window: Window) throws -> String {
        manualGeneration &+= 1
        guard group.owner(of: window) == book.active else { throw Problem.wrongOwner }
        guard group.shares(of: window).isEmpty else { throw Problem.shared }
        guard browser.sessionOwner(of: window) == nil else { throw Problem.protectedProfile }
        guard window.stillFocused() else { throw Problem.noWindow }
        let pinned = !group.isPinned(window)
        try group.setPinned(window, pinned, in: book.active)
        return pinned ? "Fäst på alla arbetsytor" : "Visas bara på " + active.name
    }

    func focus(_ handle: Window) throws {
        guard group.visibleWindows(in: book.active).contains(where: { $0 === handle }) else {
            throw Problem.changed
        }
        if try handle.minimized() { try handle.setMinimized(false) }
        try handle.focus()
        group.touch(handle, in: book.active)
    }

    func requestClose(_ window: Window) throws {
        manualGeneration &+= 1
        guard group.owner(of: window) == book.active, !group.isPinned(window) else { throw Problem.pinned }
        try window.requestClose()
    }

    /// Capture the exact linked window when the menu opens. A delayed click cannot
    /// silently act on a different foreground window.
    /// Returns what happened to the saved link.
    @discardableResult
    func move(_ current: Window, from source: UUID, to target: UUID) throws -> String {
        manualGeneration &+= 1
        guard source == book.active, source != target, book.projects.contains(where: { $0.id == target }),
              group.owner(of: current) == source else { throw Problem.changed }
        guard group.shares(of: current).isEmpty else { throw Problem.shared }
        guard browser.sessionOwner(of: current) == nil else { throw Problem.protectedProfile }
        guard current.stillFocused() else { throw Problem.noWindow }
        try group.move(current, from: source, to: target, read: { try $0.minimized() }, write: { window, hide in
            if hide && !window.stillFocused() { throw Problem.noWindow }
            try window.setMinimized(hide)
        })
        noteRemoval(of: current, from: source)
        placements.remove { $0.same(as: current) }
        return try keepSaved(current, from: source)
    }

    func canRecoverBrowser(_ candidate: Window) -> Bool {
        browser.canReview(candidate, project: book.active) && unclaimedBrowser(candidate)
    }

    private func unclaimedBrowser(_ candidate: Window) -> Bool {
        BrowserRecoveryGate.isUnclaimed(candidate, among: group.all) { $0.sameApplication(as: $1) }
    }

    /// Called only in the browser's synchronous commit after its final window checks.
    func recoverBrowser(_ window: Window, project: UUID) throws {
        guard active.id == project, Window.trusted else { throw Problem.changed }
        guard browser.sessionOwner(of: window) == nil, unclaimedBrowser(window) else {
            throw Problem.alreadyLinked
        }
        try group.recover(window, in: project, pin: false)
        manualGeneration &+= 1
    }

    /// Relink the reviewed, already visible document. Never launch, reveal or raise a window.
    func recover(_ handle: Window, document: URL, project: UUID, pin: Bool) throws {
        guard active.id == project, active.options.resources.document == document,
              Window.trusted, handle.represents(document: document) else { throw Problem.changed }
        let window = canonical(handle)
        if let owner = group.owner(of: window) {
            throw owner == project ? Problem.alreadyLinked : Problem.wrongOwner
        }
        guard try linkedDocument(document) == nil else { throw Problem.alreadyLinked }
        guard window.represents(document: document), try !window.minimized(),
              try !window.applicationHidden() else { throw Problem.changed }
        try group.recover(window, in: project, pin: pin)
        manualGeneration &+= 1
    }

    func bindProjectWindow(_ handle: Window, to id: UUID, verify: () throws -> Void = {}) throws {
        guard id == book.active else { throw Problem.wrongOwner }
        let window = canonical(handle)
        guard group.owner(of: window).map({ $0 == id }) ?? true else { throw Problem.wrongOwner }
        let hidden = try window.minimized()
        do {
            if hidden { try window.setMinimized(false) }
            try window.focus()
            try verify()
        } catch {
            if hidden { try? window.setMinimized(true) }
            throw error
        }
        guard book.active == id, group.owner(of: window).map({ $0 == id }) ?? true
        else { throw Problem.wrongOwner }
        group.bind(window, to: id)
        group.touch(window, in: id)
    }

    func select(_ id: UUID, input: PlacementInput? = nil, timing: SwitchTiming = SwitchTiming()) throws -> Bool {
        var next = book
        try next.select(id)
        return try transition(next, input: input, timing: timing)
    }

    /// Removal and the following switch share one full closure scan. Refuse a stale
    /// removal after the blocking reads, before touching visibility or switch history.
    static func prepareTransition<Handle: AnyObject>(
        _ candidate: ProjectBook, removing: UUID?, group: WindowGroup<Handle>, timing: SwitchTiming,
        closed: (Handle) -> Bool, current: () -> Bool
    ) throws -> ProjectBook {
        timing.measure(.preparation) {
            group.pruneClosed(where: closed)
        }
        guard current() else { throw Problem.changed }
        guard let removing else { return candidate }
        guard candidate.active == removing else { throw Problem.changed }
        guard group.members(in: removing).isEmpty else { throw Problem.inUse }
        var next = candidate
        try next.remove(removing)
        return next
    }

    // Keep only aggregate timing for the latest attempted workspace change.
    private func transition(
        _ candidate: ProjectBook, removing: UUID? = nil,
        input: PlacementInput? = nil, timing: SwitchTiming = SwitchTiming()
    ) throws -> Bool {
        let start = (revision, visit)
        let input = input ?? .capture()
        let next = try Self.prepareTransition(candidate, removing: removing, group: group, timing: timing,
                                              closed: { $0.closed }, current: { (revision, visit) == start })
        let changed = next.active != book.active
        do {
            let focused = try performTransition(next, timing: timing, input: input)
            if changed {
                // The report covers the switch itself. Optional placement starts afterwards.
                lastSwitch = timing.report(focused ? .completed : .focusFailed)
                // Without confirmed focus nothing is placed, so report any configured zones as unconfirmed.
                sharedPlacementFailed = !focused && hasSharedZones(in: next.active)
                if focused { placeSharedWindows(input: input) }
            }
            return focused
        } catch {
            if changed {
                lastSwitch = timing.report(error as? Problem == .incomplete ? .incomplete : .failed)
            }
            throw error
        }
    }

    // Saving is the commit point. Failure to raise a window afterwards does not undo a switch.
    private func performTransition(_ next: ProjectBook, timing: SwitchTiming, input: PlacementInput) throws -> Bool {
        if !group.all.isEmpty && !Window.trusted { throw Problem.noPermission }
        let previous = book.active
        try visibility.transition(group: group, from: previous, to: next.active, timing: timing) { excluded in
            try group.transitionBatched(
                to: next.active, excluding: excluded,
                read: { window in try timing.measure(.dock) { try window.minimizedForSwitch() } },
                begin: { window, hide in try timing.beginDock { try window.beginMinimized(hide) } },
                write: { window, hide in try timing.measure(.dock) { try window.setMinimized(hide) } },
                commit: { try timing.measure(.storage) { try persist(next) } }
            )
        }
        if previous != next.active {
            visit = UUID()
            history.removeAll { $0 == previous || $0 == next.active }
            if next.projects.contains(where: { $0.id == previous }) { history.append(previous) }
        }
        placements.clear()
        return timing.measure(.focus) {
            SwitchFocus.restore(
                group.members(in: next.active),
                uninterrupted: { input.unchanged },
                attempt: { try $0.focusForSwitch(input) },
                confirmed: { $0.switchFocusConfirmed() }
            )
        }
    }

    var previousProject: UUID? {
        history.last { id in book.projects.contains { $0.id == id } }
    }

    /// Menu actions must still point to the same previous workspace when delivered.
    func returnTarget(expected: UUID?) throws -> UUID? {
        let destination = previousProject
        if let expected, destination != expected { throw Problem.changed }
        guard let destination, destination != active.id else { return nil }
        try confirmCatalogue()
        return destination
    }

    func linkedDocument(_ file: URL) throws -> Window? {
        prune()
        let matches = group.all.filter { $0.represents(document: file) }
        guard let only = matches.first else { return nil }
        guard matches.count == 1, group.owner(of: only) == book.active else { throw Problem.wrongOwner }
        return only
    }

    func release() -> Int {
        manualGeneration &+= 1
        prune()
        return visibility.release() + group.releaseAll(read: { try $0.minimized() }, write: { try $0.setMinimized($1) })
    }

    func place(_ window: Window, in placement: ZoneDrag.Placement) throws {
        let handle = canonical(window)
        guard allowed(handle) else { throw Problem.wrongOwner }
        try apply([(handle, placement.destination)], dragStart: placement.undoFrame)
        group.touch(handle, in: book.active)
    }

    typealias ZoneSelection = ZoneCommand<Window, NSScreen>

    func zoneSelection(for window: Window?, generation: UInt64) -> ZoneSelection? {
        guard let window, allowed(window), let frame = try? window.frame(),
              let display = screen(for: frame) else { return nil }
        return ZoneSelection(window: window, display: display, generation: generation,
                             frame: frame, visit: visit, revision: revision, area: display.visibleFrame,
                             project: active.id, template: active.template(for: display.repriseKey))
    }

    func place(_ selection: ZoneSelection, zone: Int, generation: UInt64,
               input: PlacementInput = .capture()) throws {
        let current = selection.window
        guard input.unchanged, selection.matches(visit: visit, revision: revision, generation: generation)
        else { throw Problem.changed }
        let frame = try current.frame()
        guard let display = screen(for: frame), let destination = selection.destination(
            zone, on: display, generation: generation, area: display.visibleFrame,
            frame: frame, visit: visit, revision: revision,
            project: active.id, template: active.template(for: display.repriseKey),
            eligible: { allowed($0) && $0.stillFocused() }
        ) else { throw Problem.changed }
        try apply([(current, destination)]) { window, prior in
            // Never adopt a later move as the starting point for the approved command.
            guard prior == selection.frame, window.stillFocused(), input.unchanged,
                  self.screen(for: prior) === display, display.visibleFrame == selection.area,
                  selection.matches(visit: self.visit, revision: self.revision, generation: generation)
            else { throw Problem.changed }
        }
        group.touch(current, in: book.active)
    }

    private func screen(for frame: CGRect) -> NSScreen? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { $0.frame.contains(center) }
    }

    func arrange(on display: NSScreen, template: ZoneTemplate, input: PlacementInput = .capture()) throws -> String {
        guard input.unchanged else { throw Problem.changed }
        prune()
        rememberFocus()
        let area = display.visibleFrame
        let zones = template.frames(in: area)
        let order = ZoneOrder(template: template)
        var frames: [ObjectIdentifier: CGRect] = [:]
        let current = group.windows(in: book.active).filter { window in
            guard !group.isPinned(window), (try? window.minimized()) == false,
                  let frame = try? window.frame(), screen(for: frame) == display else { return false }
            frames[ObjectIdentifier(window)] = frame
            return true
        }
        guard input.unchanged else { throw Problem.changed }
        guard !current.isEmpty, zones.count == order.indices.count else { throw Problem.noGroup }
        try apply(zip(current, order.indices).map { ($0, zones[$1]) }, input: input) { window, prior in
            // A later frame read must not silently adopt a manual move to another display.
            guard frames[ObjectIdentifier(window)] == prior, NSScreen.screens.contains(display),
                  display.visibleFrame == area else { throw Problem.changed }
        }
        return order.result(eligible: current.count)
    }

    private func apply(_ targets: [(Window, CGRect)], dragStart: CGRect? = nil,
                       input: PlacementInput = .capture(),
                       verify: (Window, CGRect) throws -> Void = { _, _ in }) throws {
        manualGeneration &+= 1
        do {
            try placements.apply(targets, dragStart: dragStart, allowed: allowed,
                                 reachable: reachable, canWrite: { Window.trusted && input.unchanged },
                                 verify: verify)
        } catch Problem.incomplete {
            throw canUndo ? Problem.retryPlacement : Problem.partialPlacement
        }
    }

    private func reachable(_ area: CGRect) -> Bool {
        NSScreen.screens.contains { $0.visibleFrame.intersects(area) }
    }

    func undoPlacement() throws {
        manualGeneration &+= 1
        let input = PlacementInput.capture()
        do {
            try placements.undo(allowed: allowed, reachable: reachable, canWrite: { Window.trusted && input.unchanged })
        } catch Problem.incomplete { throw canUndo ? Problem.retryPlacement : Problem.partialPlacement }
    }
}

extension Desktop {
    struct Sharing {
        let owner: UUID
        let workspaces: Set<UUID>
        let zones: [UUID: SharedZone]
        let pinned: Bool
        /// Known without file access. Sharing performs the complete check again.
        let reserved: Bool

        func includes(_ workspace: UUID) -> Bool { owner == workspace || workspaces.contains(workspace) }
    }

    /// Nil for a window without an explicit link. Reads only process-local state.
    func sharing(for window: Window?) -> Sharing? {
        guard let window, let owner = group.owner(of: window) else { return nil }
        let shares = group.shares(of: window)
        var zones: [UUID: SharedZone] = [:]
        for id in shares.union([owner]) { zones[id] = group.zone(of: window, in: id) }
        return Sharing(owner: owner, workspaces: shares, zones: zones, pinned: group.isPinned(window),
                       reserved: browser.sessionOwner(of: window) != nil)
    }

    /// What the link command means for a window in the active workspace.
    enum LinkAction: Equatable {
        case link, unlink
        /// The window belongs to `owner`. The active workspace starts or stops showing it.
        case join(owner: UUID), leave(owner: UUID)
    }

    static func linkAction<Handle: AnyObject>(
        for handle: Handle, in active: UUID, group: WindowGroup<Handle>
    ) throws -> LinkAction {
        guard let owner = group.owner(of: handle) else { return .link }
        guard !group.isPinned(handle) else { throw owner == active ? Problem.pinned : Problem.pinnedEverywhere }
        if owner == active { return .unlink }
        return group.isMember(handle, of: active) ? .leave(owner: owner) : .join(owner: owner)
    }

    /// Changes only the active workspace's own share and returns the unchanged owner. `minimized` must be
    /// a fresh read that also covers a hidden app. `confirm` runs last, after every blocking read.
    static func changeMembership<Handle: AnyObject>(
        _ handle: Handle, joining: Bool, in active: UUID, group: WindowGroup<Handle>,
        minimized: (Handle) throws -> Bool, confirm: () throws -> Void
    ) throws -> UUID {
        let action = try linkAction(for: handle, in: active, group: group)
        let owner: UUID
        switch action {
        case .join(let id) where joining: owner = id
        case .leave(let id) where !joining: owner = id
        default: throw Problem.changed
        }
        do { try group.settleRestored(handle, read: minimized) } catch { throw Problem.notVisible }
        try confirm()
        guard try linkAction(for: handle, in: active, group: group) == action else { throw Problem.changed }
        try group.setShared(handle, with: active, joining, in: owner)
        return owner
    }

    private func changeMembership(_ window: Window, joining: Bool, visit: UUID, generation: UInt64) throws -> UUID {
        try Self.changeMembership(window, joining: joining, in: book.active, group: group, minimized: {
            // Read both. A window in a hidden app is not minimized, but it is not visible either.
            let minimized = try $0.minimized()
            return try $0.applicationHidden() || minimized
        }, confirm: {
            guard window.stillFocused() else { throw Problem.noWindow }
            guard self.visit == visit, manualGeneration == generation else { throw Problem.changed }
        })
    }

    private func joinSharing(_ window: Window, allowProfileCheck: Bool) throws -> String {
        let start = (visit: visit, generation: manualGeneration)
        if browser.needsProfileCheck(window) {
            guard allowProfileCheck else { throw Problem.possibleProfile }
            try confirmCatalogue()
        }
        try requireShareable(window)
        let owner = try changeMembership(window, joining: true, visit: start.visit, generation: start.generation)
        // A failed save throws its own text, which says that the change applies now.
        let note = try keepSaved(window, from: owner)
        return Self.joinedMessage(app: window.appName, owner: workspaceName(owner) ?? "en annan arbetsyta",
                                  here: active.name) + " " + note
    }

    private func leaveSharing(_ window: Window) throws -> String {
        let owner = try changeMembership(window, joining: false, visit: visit, generation: manualGeneration)
        noteRemoval(of: window, from: owner)
        placements.remove { $0.same(as: window) }
        try keepSaved(window, from: owner, consent: false)
        return Self.leftMessage(app: window.appName, owner: workspaceName(owner) ?? "en annan arbetsyta",
                                here: active.name)
    }

    /// A menu row for a workspace that shows a shared window without owning it. Never starts sharing.
    func endSharingHere(_ window: Window, from source: UUID) throws -> String {
        guard source == book.active else { throw Problem.changed }
        manualGeneration &+= 1
        guard window.stillFocused() else { throw Problem.noWindow }
        return try leaveSharing(window)
    }

    static func joinedMessage(app: String, owner: String, here: String) -> String {
        "\(app) är nu kopplat till både \(owner) och \(here). Det är samma fönster med samma innehåll och konto."
    }

    static func leftMessage(app: String, owner: String, here: String) -> String {
        "\(app) är inte längre kopplat till \(here). Fönstret är fortfarande öppet och tillhör \(owner)."
    }

    static func unlinkedMessage(app: String, owner: String, shared: [String], removed: Bool) -> String {
        let rule = removed ? " och den sparade kopplingen är borttagen" : ""
        guard !shared.isEmpty else { return "\(app) har kopplats loss" + rule }
        return "\(app) har kopplats loss från \(owner) och alla arbetsytor som delade fönstret: "
            + shared.joined(separator: ", ") + (removed ? ". Den sparade kopplingen är borttagen." : ".")
    }

    /// Every blocking check before a window may appear in more workspaces.
    private func requireShareable(_ window: Window) throws {
        guard browser.sessionOwner(of: window) == nil else { throw Problem.protectedProfile }
        // An ordinary Edge link may be old, so check the profile again before widening access.
        if browser.needsProfileCheck(window) {
            guard browser.permitsOrdinaryBinding(window, projects: book.projects.map(\.id))
            else { throw Problem.possibleProfile }
        }
        guard !book.projects.contains(where: {
            $0.options.resources.document.map(window.represents) == true
        }) else { throw Problem.dedicated }
    }

    private func requireSharingOwner(_ window: Window, source: UUID, target: UUID) throws {
        guard source == book.active, group.owner(of: window) == source,
              book.projects.contains(where: { $0.id == target }) else { throw Problem.changed }
        guard !group.isPinned(window) else { throw Problem.pinned }
    }

    /// Focus and profile checks can block. Repeat the process-local checks right before a change.
    private func confirmSharing(_ window: Window, source: UUID, target: UUID,
                                visit: UUID, generation: UInt64) throws {
        guard window.stillFocused() else { throw Problem.noWindow }
        guard self.visit == visit, manualGeneration == generation else { throw Problem.changed }
        try requireSharingOwner(window, source: source, target: target)
    }

    /// Returns what happened to the saved link, or nothing if there is none to update.
    @discardableResult
    func setSharing(_ window: Window, with target: UUID, _ enabled: Bool, from source: UUID) throws -> String {
        manualGeneration &+= 1
        let start = (visit: visit, generation: manualGeneration)
        try requireSharingOwner(window, source: source, target: target)
        guard source != target else { throw Problem.changed }
        if enabled { try requireShareable(window) }
        try confirmSharing(window, source: source, target: target,
                           visit: start.visit, generation: start.generation)
        try group.setShared(window, with: target, enabled, in: source)
        if !enabled { noteRemoval(of: window, from: source) }
        return try keepSaved(window, from: source, consent: enabled)
    }

    /// Stores a choice for later switches. Never moves the window now.
    @discardableResult
    func setSharedZone(_ zone: SharedZone?, for window: Window, in target: UUID, from source: UUID) throws -> String {
        manualGeneration &+= 1
        let start = (visit: visit, generation: manualGeneration)
        try requireSharingOwner(window, source: source, target: target)
        try confirmSharing(window, source: source, target: target,
                           visit: start.visit, generation: start.generation)
        try group.setZone(zone, for: window, in: target, owner: source)
        return try keepSaved(window, from: source, consent: zone != nil)
    }

    /// Reads only process-local state.
    private func hasSharedZones(in project: UUID) -> Bool {
        group.members(in: project).contains {
            !group.shares(of: $0).isEmpty && group.zone(of: $0, in: project) != nil
        }
    }

    /// The switch has already committed, so a failure here never undoes it. Minimized or
    /// hidden windows, other displays and edited layouts are skipped without any write.
    private func placeSharedWindows(input: PlacementInput) {
        let project = active
        // Placement never bumps manualGeneration itself. A new value means a later user action.
        let start = (revision, visit, manualGeneration)
        func current() -> Bool {
            (revision, visit, manualGeneration) == start && active == project
        }
        var prepared: [ObjectIdentifier: (zone: SharedZone, frame: CGRect, display: NSScreen, area: CGRect)] = [:]
        var targets: [(Window, CGRect)] = []
        for window in group.members(in: project.id) {
            guard let zone = group.zone(of: window, in: project.id) else { continue }
            guard input.unchanged else { return }
            guard placeableShared(window, in: project.id), let frame = try? window.frame(),
                  let display = screen(for: frame) else { continue }
            let area = display.visibleFrame
            let key = display.repriseKey
            guard let target = zone.destination(display: key, template: project.template(for: key), area: area),
                  target != frame else { continue }
            // The reads above can block. Never prepare a choice that changed meanwhile.
            guard current(), group.zone(of: window, in: project.id) == zone else {
                sharedPlacementFailed = true
                return
            }
            prepared[ObjectIdentifier(window)] = (zone, frame, display, area)
            targets.append((window, target))
        }
        guard !targets.isEmpty, input.unchanged else { return }
        do {
            try placements.apply(targets, allowed: allowed, reachable: reachable,
                                 canWrite: { Window.trusted && input.unchanged && current() }) { window, prior in
                guard let expected = prepared[ObjectIdentifier(window)], prior == expected.frame,
                      self.placeableShared(window, in: project.id),
                      self.screen(for: prior) === expected.display,
                      expected.display.visibleFrame == expected.area,
                      // Last, because placeableShared performs blocking reads.
                      self.group.zone(of: window, in: project.id) == expected.zone,
                      current(), input.unchanged
                else { throw Problem.changed }
            }
        } catch {
            sharedPlacementFailed = true
        }
    }

    private func placeableShared(_ window: Window, in project: UUID) -> Bool {
        !group.shares(of: window).isEmpty && group.isMember(window, of: project) && !group.isPinned(window)
            && group.unowned(window) && allowed(window)
            && (try? window.minimized()) == false && (try? window.applicationHidden()) == false
    }
}

// MARK: - Durable links

extension Desktop {
    /// An explicit unlink, move or ended share must not be undone by a saved rule in this run.
    private func noteRemoval(of window: Window, from project: UUID) {
        guard let id = NSWorkspace.shared.runningApplications.first(where: { window.belongs(to: $0) })?
            .bundleIdentifier else { return }
        removedLinks[project, default: []].insert(id.lowercased())
    }

    func wasRemoved(_ bundleID: String, from project: UUID) -> Bool {
        removedLinks[project]?.contains(bundleID.lowercased()) == true
    }

    /// Only a new explicit approval of the rule lifts the block.
    func allowRestoring(_ bundleID: String, in project: UUID) {
        removedLinks[project]?.remove(bundleID.lowercased())
    }

    private func workspaceName(_ id: UUID) -> String? { book.projects.first { $0.id == id }?.name }

    private func process(of window: Window) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { window.belongs(to: $0) }
    }

    /// The window is already unlinked. Attempt both removals even if one fails.
    private func forgetSavedLinks(of window: Window, owner: UUID) throws -> Bool {
        var removed = false, failed = false
        if let id = process(of: window)?.bundleIdentifier {
            // Unsupported apps never have a rule, so an unreadable store does not concern them.
            if LinkPolicy.allows(id) {
                do { removed = try autoLink.remove(id, owner: owner) } catch { failed = true }
            }
        } else { failed = true }
        var resumeFailed = false
        do { try removeResumeOnDetach(window, owner: owner) } catch { resumeFailed = true }
        if failed { throw AutoLinkFailure.notRemoved }
        if resumeFailed { throw AutoLinkFailure.resumeNotRemoved }
        return removed
    }

    /// A rule names an app, so a second running copy with the same identifier counts as the same app.
    private func sameApp(_ first: Window, _ second: Window) -> Bool {
        if first.sameApplication(as: second) { return true }
        guard let id = process(of: first)?.bundleIdentifier else { return false }
        return id.lowercased() == process(of: second)?.bundleIdentifier?.lowercased()
    }

    /// Another window of the same app with the same owner but other sharing. One rule cannot describe both.
    private func sharedDifferently(_ window: Window, owner: UUID) -> Bool {
        let shares = group.shares(of: window)
        let live = group.owner(of: window)
        return group.all.contains { other in
            other !== window && group.owner(of: other) == owner && !other.closed && sameApp(other, window)
                && (live != owner || group.shares(of: other) != shares
                    || shares.union([owner]).contains { group.zone(of: other, in: $0) != group.zone(of: window, in: $0) })
        }
    }

    static func listed(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " och " + last
    }

    /// The owner first, then the other workspaces in the user's order.
    private func memberNames(of window: Window) -> String {
        guard let live = sharing(for: window) else { return active.name }
        return Self.listed([workspaceName(live.owner)].compactMap { $0 }
            + book.projects.filter { live.workspaces.contains($0.id) }.map(\.name))
    }

    /// The live change has already succeeded. Updates the app's rule. Without one, an explicit link, share,
    /// move or zone is the consent to create it. `consent` is false for a change that only takes away.
    @discardableResult
    private func keepSaved(_ window: Window, from source: UUID, consent: Bool = true) throws -> String {
        guard let live = sharing(for: window), !live.pinned,
              let id = process(of: window)?.bundleIdentifier, LinkPolicy.allows(id)
        else { return consent ? startSavingLink(of: window) : "" }
        if try autoLink.followLive(
            id, from: source, to: live.owner, live: .init(shares: live.workspaces, zones: live.zones),
            several: { sharedDifferently(window, owner: source) }
        ) {
            allowRestoring(id, in: live.owner)
            return "Sparat på \(memberNames(of: window))."
        }
        // A pending save reads the current state when it commits.
        if pendingLinks.contains(window) { return "Sparar kopplingen…" }
        return consent ? startSavingLink(of: window) : ""
    }

    /// Saves the window's app with the live owner, shares and zones. Only the app's identity is checked, off
    /// the main thread, so the user may switch workspace meanwhile. Returns the feedback to show immediately.
    private func startSavingLink(of window: Window) -> String {
        func sessionOnly(_ reason: SaveWorkspacePlan.Reason) -> String {
            "Gäller tills Reprise avslutas. \(reason.text)."
        }
        guard let state = sharing(for: window), let app = process(of: window) else { return sessionOnly(.ended) }
        if let reason = SaveWorkspacePlan.refusal(
            owner: state.owner, active: state.owner, pinned: state.pinned, reserved: state.reserved,
            bundleID: app.bundleIdentifier, regular: app.activationPolicy == .regular,
            standardLocation: app.bundleURL.map(LinkPolicy.isStandardLocation) == true
        ) { return sessionOnly(reason) }
        guard let id = app.bundleIdentifier, let url = app.bundleURL else { return sessionOnly(.unsupported) }
        let hadRule: Bool
        do { hadRule = try autoLink.hasRule(for: id) }
        catch { return "Kopplingen sparades inte. " + error.localizedDescription }

        let token = pendingLinks.begin(window)
        let workspace = state.owner, pid = app.processIdentifier
        Task { @MainActor [weak self] in
            let captured = try? await Task.detached(priority: .userInitiated) {
                try ResumeSignature.capture(LinkApp.self, workspace: workspace, bundleID: id, at: url, pid: pid)
            }.value
            // An explicit unlink has already given its own feedback.
            guard let self, self.pendingLinks.finish(window, token) else { return }
            // Save first: optional chaining would skip the save itself without a listener.
            let notice = self.finishSavingLink(of: window, process: app, captured: captured, hadRule: hadRule)
            self.linkNotice?(notice)
        }
        return "Sparar kopplingen…"
    }

    /// No suspension from here on, so an unlink or a move comes entirely before or after the save.
    private func finishSavingLink(of window: Window, process: NSRunningApplication, captured: LinkApp?,
                                  hadRule: Bool) -> String {
        let unsaved = "Kopplingen för \(window.appName) sparades inte. "
        guard let captured else { return unsaved + SaveWorkspacePlan.Reason.signature.text + "." }
        guard !process.isTerminated, let live = sharing(for: window)
        else { return unsaved + "Appen eller fönstret stängdes under kontrollen." }
        guard !live.pinned else { return unsaved + SaveWorkspacePlan.Reason.pinned.text + "." }
        do {
            try confirmCatalogue()
            // The window may have been moved during the check. The live owner is the user's latest choice.
            guard workspaceName(live.owner) != nil, let app = captured.owned(by: live.owner)
            else { throw Problem.changed }
            if let reason = try autoLink.commit(
                app, live: .init(shares: live.workspaces, zones: live.zones), hadRule: hadRule,
                differs: sharedDifferently(window, owner: live.owner),
                removed: { wasRemoved(app.bundleID, from: $0) }, ownerName: workspaceName
            ) { return unsaved + reason.text + "." }
            allowRestoring(app.bundleID, in: live.owner)
            return "Kopplingen för \(window.appName) är sparad på \(memberNames(of: window))."
        } catch { return unsaved + error.localizedDescription }
    }

    /// Any workspace counts. A second window of a linked app is never adopted.
    func linkedWindow(in app: NSRunningApplication) -> Window? {
        prune()
        return group.all.first { $0.belongs(to: app) }
    }

    /// The same exclusions as manual sharing. Document checks can block on another process.
    private func requireRestorable(_ window: Window) throws {
        guard browser.sessionOwner(of: window) == nil, !browser.needsProfileCheck(window)
        else { throw Problem.protectedProfile }
        guard !book.projects.contains(where: {
            $0.options.resources.document.map(window.represents) == true
        }) else { throw Problem.dedicated }
    }

    /// Links without raising, activating, revealing or moving. `verify` runs after every blocking
    /// read. A failure leaves no partial link. The active workspace must be the owner or a saved share,
    /// since the window is visible there.
    func restoreLink(_ window: Window, plan: RestoreRules.Plan, owner: UUID, verify: () throws -> Void) throws {
        guard Window.trusted, group.owner(of: canonical(window)) == nil else { throw Problem.alreadyLinked }
        try requireRestorable(window)
        try verify()
        guard book.projects.contains(where: { $0.id == owner }), unclaimedBrowser(window)
        else { throw Problem.changed }
        try Self.recover(window, plan: plan, owner: owner, active: active.id, group: group)
        manualGeneration &+= 1
    }

    static func recover<Handle: AnyObject>(
        _ handle: Handle, plan: RestoreRules.Plan, owner: UUID, active: UUID, group: WindowGroup<Handle>
    ) throws {
        guard owner == active || plan.shares.contains(active) else { throw Problem.changed }
        try group.recover(handle, in: owner, pin: false)
        do { try applySharing(plan, to: handle, owner: owner, group: group) }
        catch {
            group.detach(handle)
            throw error
        }
    }

    /// Replaces the sharing of an already linked window after a separate confirmation.
    func applySavedSharing(_ plan: RestoreRules.Plan, to window: Window, project: UUID,
                           verify: () throws -> Void) throws {
        try requireSharingOwner(window, source: project, target: project)
        try requireRestorable(window)
        try verify()
        try requireSharingOwner(window, source: project, target: project)
        try Self.applySharing(plan, to: window, owner: project, group: group)
        manualGeneration &+= 1
    }

    /// Process-local. Everything that can be refused is checked before the first change.
    static func applySharing<Handle: AnyObject>(
        _ plan: RestoreRules.Plan, to handle: Handle, owner: UUID, group: WindowGroup<Handle>
    ) throws {
        guard group.owner(of: handle) == owner, group.unowned(handle), !group.isPinned(handle),
              !plan.shares.contains(owner) else { throw Problem.changed }
        for id in group.shares(of: handle).subtracting(plan.shares) {
            try group.setShared(handle, with: id, false, in: owner)
        }
        for id in plan.shares { try group.setShared(handle, with: id, true, in: owner) }
        guard !plan.shares.isEmpty else { return }
        for id in plan.shares.union([owner]) {
            try group.setZone(plan.zones[id], for: handle, in: id, owner: owner)
        }
    }
}

extension Desktop {
    struct Suggestion: Equatable {
        let project: UUID
        let display: UUID
        let roles: [UUID]
        let layout: ZoneTemplate

        /// Approval covers only the display override. A generated ratio name
        /// must never replace a user-created layout with the same name.
        func applying(to options: ProjectOptions, accept: Bool) throws -> ProjectOptions {
            guard options.learning, options.history.suggestion(display: display, roles: roles) == layout
            else { throw Problem.changed }
            var next = options
            if accept { next.byDisplay[display.uuidString] = layout }
            next.history.dismiss(display: display, roles: roles)
            try next.validate()
            return next
        }
    }

    private func columns(on screen: NSScreen) -> ColumnObservation? {
        var frames: [UUID: CGRect] = [:]
        for handle in group.windows(in: active.id) where !group.isPinned(handle) {
            guard let minimized = try? handle.minimized() else { return nil }
            if minimized { continue }
            guard let frame = try? handle.frame() else { return nil }
            if screen.visibleFrame.intersects(frame) { frames[handle.roleID] = frame }
        }
        return ColumnObservation(frames: frames, in: screen.visibleFrame)
    }

    func recordAdjustment(_ window: Window) throws {
        guard active.options.learning else { return }
        let handle = canonical(window)
        guard group.owner(of: handle) == active.id, !group.isPinned(handle),
              let frame = try? handle.frame(), let display = screen(for: frame),
              let key = display.repriseKey.flatMap(UUID.init(uuidString:)),
              let value = columns(on: display), value.roles.contains(handle.roleID) else { return }
        try configure(active.id) {
            try $0.history.record(display: key, roles: value.roles, visit: visit, widths: value.widths)
        }
    }

    func suggestion(on screen: NSScreen) -> Suggestion? {
        guard active.options.learning, let key = screen.repriseKey.flatMap(UUID.init(uuidString:)),
              let value = columns(on: screen),
              let layout = active.options.history.suggestion(display: key, roles: value.roles),
              layout.widths != active.template(for: screen.repriseKey).widths
                  || active.template(for: screen.repriseKey).rows != 1 else { return nil }
        return Suggestion(project: active.id, display: key, roles: value.roles, layout: layout)
    }

    func resolve(_ proposal: Suggestion, on screen: NSScreen, accept: Bool) throws {
        guard NSScreen.screens.contains(screen), suggestion(on: screen) == proposal else { throw Problem.changed }
        try configure(proposal.project) { $0 = try proposal.applying(to: $0, accept: accept) }
    }
}

extension Desktop {
    /// Immutable evidence for one reviewed save or restore. It never carries live handles.
    struct PositionPlan: Equatable {
        fileprivate let saving: Bool
        fileprivate let saved: SessionArrangement?
        fileprivate let arrangement: SessionArrangement
        fileprivate let review: PositionReview

        init(saving: Bool, saved: SessionArrangement?, project: UUID,
             visit: UUID, revision: Int64, generation: UInt64,
             displays: [UUID: CGRect], frames: [UUID: CGRect]) throws {
            guard !frames.isEmpty else { throw Problem.noPositions }
            guard saved == nil || saved?.project == project else { throw Problem.changed }
            let candidate = saving
                ? SessionArrangement(project: project, windows: frames, displays: displays)
                : saved
            guard let candidate else { throw Problem.positionScreen }
            let destination = saving ? frames : candidate.targets(for: project, displays: displays)
            guard let destination else { throw Problem.positionScreen }
            guard destination.keys == frames.keys else { throw Problem.positionMembers }
            guard let review = PositionReview(project: project, visit: visit, revision: revision,
                                              generation: generation, displays: displays,
                                              current: frames, targets: destination)
            else { throw Problem.positionScreen }
            self.saving = saving
            self.saved = saved
            self.arrangement = candidate
            self.review = review
        }

        var count: Int { arrangement.count }
        var displayCount: Int { arrangement.displayCount }
        var changedCount: Int { review.changed.count }
    }

    /// A dictionary lookup only, so browsing the menu never reads window state.
    var savedPositions: SessionArrangement? { positions[book.active] }

    func previewPositions(saving: Bool) throws -> PositionPlan {
        try positionEvidence(saving: saving).plan
    }

    func commitPositions(_ plan: PositionPlan) throws {
        guard NSEvent.pressedMouseButtons & 1 == 0 else { throw Problem.changed }
        try confirmCatalogue()
        let fresh = try positionEvidence(saving: plan.saving)
        guard fresh.plan == plan, Window.trusted, NSEvent.pressedMouseButtons & 1 == 0 else { throw Problem.changed }

        let review = plan.review
        if plan.saving {
            positions[review.project] = plan.arrangement
            return
        }

        let targets = try review.changed.map { role -> (Window, CGRect) in
            guard let window = fresh.windows[role], let target = review.targets[role] else {
                throw Problem.changed
            }
            return (window, target)
        }
        // An empty apply would discard the previous placement undo.
        guard !targets.isEmpty else { return }

        // apply advances the generation once before its first write.
        let generation = review.generation &+ 1
        try apply(targets) { window, prior in
            guard Window.trusted,
                  book.active == review.project,
                  visit == review.visit,
                  revision == review.revision,
                  manualGeneration == generation,
                  review.current[window.roleID] == prior,
                  (try? positionDisplays()) == review.displays,
                  group.owner(of: window) == review.project, !group.isPinned(window),
                  group.unowned(window), allowed(window), window.alive,
                  (try? window.minimized()) == false, (try? window.applicationHidden()) == false,
                  NSEvent.pressedMouseButtons & 1 == 0 else { throw Problem.changed }
        }
    }

    func forgetPositions() {
        positions[book.active] = nil
    }

    /// Read-only: closed handles are skipped here and left for the ordinary prune.
    private func positionEvidence(saving: Bool) throws -> (plan: PositionPlan, windows: [UUID: Window]) {
        guard Window.trusted else { throw Problem.noPermission }
        let project = book.active
        let saved = savedPositions
        guard saving || saved != nil else { throw Problem.changed }

        let displays = try positionDisplays()
        var windows: [UUID: Window] = [:]
        var frames: [UUID: CGRect] = [:]
        for window in group.windows(in: project) {
            if group.isPinned(window) || window.closed { continue }
            guard group.unowned(window), allowed(window) else { throw Problem.changed }
            guard let frame = try window.positionFrame() else { continue }
            guard windows.updateValue(window, forKey: window.roleID) == nil else { throw Problem.changed }
            frames[window.roleID] = frame
        }
        guard try positionDisplays() == displays else { throw Problem.changed }
        let plan = try PositionPlan(saving: saving, saved: saved, project: project, visit: visit,
                                    revision: revision, generation: manualGeneration,
                                    displays: displays, frames: frames)
        return (plan, windows)
    }

    /// Every display needs a unique identity. A partial map could hide a layout change.
    private func positionDisplays() throws -> [UUID: CGRect] {
        var displays: [UUID: CGRect] = [:]
        for screen in NSScreen.screens {
            guard let key = screen.repriseKey.flatMap(UUID.init(uuidString:)),
                  displays.updateValue(screen.visibleFrame, forKey: key) == nil else { throw Problem.changed }
        }
        return displays
    }
}

/// In-memory ownership lookups for the workspace window switcher.
extension Desktop {
    func cycleIncludes(_ window: Window) -> Bool {
        group.visibleWindows(in: book.active).contains { $0 === window }
    }

    func cycleLink(of window: Window) -> (linked: Bool, pinned: Bool) {
        let handle = canonical(window)
        return (group.owner(of: handle) != nil, group.isPinned(handle))
    }

    func cycleAllows(_ app: NSRunningApplication) -> Bool {
        group.cycleAllowsApplication(in: book.active) { $0.belongs(to: app) }
    }
}

// MARK: - Assistant handoff

extension Desktop {
    struct AgentMove {
        let window: Window
        let before: CGRect
        let after: CGRect
    }

    /// Only an unowned window outside Edge can join a handoff. Edge needs its own profile review.
    func requireAgentEligible(_ window: Window) throws {
        guard Window.trusted else { throw Problem.noPermission }
        let browserWindow = browser.sessionOwner(of: window) != nil || browser.needsProfileCheck(window)
        if let problem = AgentProblem.rejection(owner: group.owner(of: canonical(window)),
                                                active: book.active, browser: browserWindow) { throw problem }
    }

    /// Read-only evidence in the caller's order. Refuse closed, hidden or ambiguous windows.
    func agentFrames(_ windows: [Window]) throws -> [CGRect] {
        try windows.map { window in
            try requireAgentEligible(window)
            guard let frame = try? window.positionFrame() else { throw AgentProblem.notVisible }
            return frame
        }
    }

    /// Link only after every placement succeeds. A failed batch rolls back and links nothing.
    func placeAndBindAgentWindows(_ moves: [AgentMove], project: UUID, input: PlacementInput,
                                  verify: () throws -> Void) throws {
        guard !moves.isEmpty, book.active == project, input.unchanged else { throw Problem.changed }
        try confirmCatalogue()
        let start = (visit, revision)
        // apply advances the generation once before its first write.
        let generation = manualGeneration &+ 1
        let before = Dictionary(moves.map { (ObjectIdentifier($0.window), $0.before) }, uniquingKeysWith: { first, _ in first })
        try apply(moves.map { ($0.window, $0.after) }, input: input) { window, prior in
            try verify()
            try requireAgentEligible(window)
            guard before[ObjectIdentifier(window)] == prior, book.active == project,
                  (visit, revision) == start, manualGeneration == generation, window.alive,
                  (try? window.minimized()) == false, (try? window.applicationHidden()) == false
            else { throw Problem.changed }
        }
        for move in moves { try requireAgentEligible(move.window) }
        for move in moves { try group.recover(move.window, in: project, pin: false) }
    }
}
