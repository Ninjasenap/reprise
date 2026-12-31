import AppKit
import RepriseCore
import RepriseMac

@MainActor
protocol MenuSnapshotWindow: AnyObject {
    var appName: String { get }
    var applicationEnded: Bool { get }
    var closed: Bool { get }
    var bundleIdentifier: String? { get }
    var appKey: AppKey? { get }
    var dialIcon: NSImage? { get }
}

extension MenuSnapshotWindow {
    var bundleIdentifier: String? { nil }
    var appKey: AppKey? { nil }
    var dialIcon: NSImage? { nil }
}

extension ManagedWindow: MenuSnapshotWindow {
    var bundleIdentifier: String? { application.bundleIdentifier }
    var appKey: AppKey? { AppKey.forProcess(application) }
    var dialIcon: NSImage? { appKey.flatMap { AppIcons.shared.entry(for: $0)?.icon } ?? application.icon }
}

extension WindowGroup {
    func pruneClosed(where closed: (Handle) -> Bool) {
        for window in all where closed(window) { detach(window) }
    }
}

extension WindowGroup where Handle: MenuSnapshotWindow {
    /// One closure check per handle, even for pins shared across workspaces.
    /// Read the catalogue after the potentially blocking checks, as in the dial.
    func menuSnapshot(
        book catalogue: @autoclosure () -> ProjectBook, display: String?, refresh: Bool, includeLocal: Bool = true,
        closed: (Handle) -> Bool = { $0.closed }
    ) -> (items: [DialItem], windows: [LocalWindow<Handle>]) {
        if refresh { pruneClosed(where: closed) }
        let book = catalogue()
        var windows: [LocalWindow<Handle>] = []
        let items = book.projects.map { project in
            var shown: [DialWindow] = []
            for window in visibleWindows(in: project.id) where refresh || !window.applicationEnded {
                let name = window.appName, pinned = isPinned(window), serial = serial(of: window)
                let zone = zone(of: window, in: project.id).map { $0.index + 1 }
                shown.append(DialWindow(app: name, bundleID: window.bundleIdentifier, zone: zone, pinned: pinned,
                                        shared: !shares(of: window).isEmpty, icon: window.dialIcon, handle: window,
                                        serial: serial, appKey: window.appKey))
                if refresh && includeLocal && project.id == book.active {
                    let others = book.projects.filter { $0.id != project.id && isMember(window, of: $0.id) }
                    windows.append(LocalWindow(handle: window, app: name, zone: zone, pinned: pinned,
                                               others: others.map(\.name), serial: serial))
                }
            }
            return DialItem(project: project, windows: DialWindow.arranged(shown), display: display,
                            snapshot: !refresh)
        }
        return (items, LocalWindow.numbered(windows))
    }
}

/// One row in the list of windows linked to the active workspace. Knows no title.
@MainActor
struct LocalWindow<Handle: AnyObject> {
    let handle: Handle
    let app: String
    /// As shown to the user, from 1.
    let zone: Int?
    let pinned: Bool
    /// Other workspaces that show the window, for one that is not pinned.
    let others: [String]
    let serial: Int
    /// Set only when the app has several rows.
    var number: Int?

    var label: String {
        var parts = [app + (number.map { " (\($0))" } ?? "")]
        if let zone { parts.append("Zon \(zone)") }
        if pinned { parts.append("Fäst på alla arbetsytor") }
        else if !others.isEmpty { parts.append("Delas med " + Desktop.listed(others)) }
        return parts.joined(separator: " · ")
    }

    var symbol: String { pinned ? "pin.fill" : others.isEmpty ? "macwindow" : "square.on.square" }

    /// Numbers windows as in the dial. The rows keep their order.
    static func numbered(_ rows: [Self]) -> [Self] {
        let order = rows.indices.sorted {
            (rows[$0].zone ?? .max, rows[$0].serial) < (rows[$1].zone ?? .max, rows[$1].serial)
        }
        var next = rows
        for (index, number) in zip(order, WindowNumbers.assign(order.map { rows[$0].app })) { next[index].number = number }
        return next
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
    /// Windows that the latest switch could not hide or show. They never stop the switch.
    private(set) var skippedWindows = 0
    /// What the latest committed switch did about focus and zones. Counts only.
    private(set) var switchOutcome: SwitchOutcome?
    private var silentApps = 0
    /// Set from the user's choice. Off keeps every link manual and leaves unlinked windows alone.
    var linksAutomatically = false
    let browser = ProjectBrowser()
    private let store: ProjectStore
    private(set) var revision: Int64
    private var undoProposal: (book: ProjectBook, revision: Int64)?
    var canUndoConfiguration: Bool { undoProposal?.revision == revision }
    private(set) var book: ProjectBook {
        didSet {
            let remaining = Set(book.projects.map(\.id))
            positions = positions.filter { remaining.contains($0.key) }
            for old in oldValue.projects where !remaining.contains(old.id) {
                group.moveRemembered(from: old.id, to: book.active)
            }
        }
    }
    /// Processes of apps that Reprise is opening right now.
    var isArriving: @MainActor (NSRunningApplication) -> Bool = { _ in false }
    private let placements = PlacementHistory<Window>()
    private var reached = ReachedFrames<Window>()
    private var handMoves = HandMoves<Window>()
    /// The latest placement outside a switch left out a window with a zone here, because it was not in view.
    private var placementWaits = false
    // Opaque role IDs and geometry live only for this process and project.
    private var positions: [UUID: SessionArrangement] = [:]
    private(set) var visit = UUID()
    private(set) var manualGeneration: UInt64 = 0
    private var history: [UUID] = []
    /// Identities of apps unlinked in each workspace. Also covers apps that cannot be saved.
    private var removedLinks: [UUID: Set<AppKey>] = [:]
    /// Zones replaced by the latest placement, for undo.
    private var replacedZones: [(window: Window, workspace: UUID, zone: SharedZone?)] = []
    private let autoLink: AutoLink
    private let pendingLinks = AutoLinkPending<Window>()
    private var minimizedZones = MinimizedZones<Window> { $0.same(as: $1) }
    /// Links or focus order may have changed. Only schedules work.
    var linksChanged: (@MainActor () -> Void)?
    /// The same moment, for the record of linked windows. Only schedules work.
    var recordChanged: (@MainActor () -> Void)?
    /// The window server's number of each linked window that has been seen alone in view. A number stays with its
    /// window for as long as the window exists, so it is also right while the window is out of view.
    private var numbers: [(window: Window, noted: HiddenWindow)] = []
    var linkedWindows: [Window] { group.linked }
    /// Receives the outcome of a save that continues after the command that started it has returned.
    var linkNotice: (@MainActor (String, StatusNotice.Kind) -> Void)?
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
        case protectedProfile = "En arbetsytas eget Edge-fönster hör bara till den arbetsytan."
        case projectBrowser = "Det är en arbetsytas eget Edge-fönster. Byt till den arbetsytan och använd Återkoppla Edge-fönstret."
        case inUse = "Koppla loss arbetsytans fönster innan du tar bort den."
        case incomplete = "Några fönster kunde inte återställas. Kontrollera Dock."
        case unsupported = "Appen kunde inte bekräfta placeringen. Reprise försökte återställa den."
        case noGroup = "Koppla först ett fönster på den här skärmen med Hyper + W."
        case noPositions = "Koppla minst ett synligt fönster som inte är fäst på alla arbetsytor."
        case positionScreen = "Varje fönster behöver rymmas helt på en skärm. Vid återställning behöver du samma skärmar med lika stor tillgänglig yta som när du sparade."
        case positionMembers = "De synliga, kopplade fönstren har ändrats. Visa samma fönster igen eller spara nya lägen."
        case partialPlacement = "Alla fönsterlägen kunde inte återställas. Kontrollera fönstren. Reprise hoppar över fönster som har flyttats sedan placeringen."
        case retryPlacement = "Alla fönsterlägen kunde inte återställas. Välj Ångra placering i menyn för att försöka igen med de fönster som återstår."
        case noPermission = "Fönsterstyrning saknar åtkomst. Öppna Reprises meny för mer information."
        case externalEdit = "Listan över arbetsytor har ändrats av en annan instans. Reprise har läst in den sparade versionen. Granska den innan du fortsätter."
        case restart = "Listan över arbetsytor har ändrats. Välj Mer › Visa alla dolda fönster i menyn och starta om Reprise för att läsa in ändringen utan att blanda fönster."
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
        group.changed = { [weak self] in
            self?.linksChanged?()
            self?.recordChanged?()
        }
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
        group.pruneClosed(where: Window.closedCheck())
        minimizedZones.prune { $0.applicationEnded }
        reached.prune { $0.applicationEnded }
        handMoves.prune { $0.applicationEnded }
    }

    func items(display: String? = nil, refresh: Bool = true) -> [DialItem] {
        group.menuSnapshot(book: book, display: display, refresh: refresh, includeLocal: false,
                           closed: Window.closedCheck()).items
    }

    func menuSnapshot(
        display: String?, refresh: Bool
    ) -> (items: [DialItem], windows: [LocalWindow<Window>]) {
        group.menuSnapshot(book: book, display: display, refresh: refresh, closed: Window.closedCheck())
    }

    private func canonical(_ window: Window) -> Window {
        group.all.first { $0 === window || $0.same(as: window) } ?? window
    }

    func allowed(_ window: Window) -> Bool {
        if let source = browser.sessionOwner(of: window), source != book.active { return false }
        // Placing a window links it here, so a window from another workspace is welcome too.
        guard !linksAutomatically else { return true }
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

    /// The project whose own Edge window this is. Nil for every other window, the ordinary Edge's included.
    private func browserProject(of window: Window) -> UUID? {
        browser.sessionOwner(of: window) ?? leftoverProject(of: window)
    }

    /// A project's own Edge from before a restart of Reprise. It has to be reconnected before it can be linked.
    func leftoverProject(of window: Window) -> UUID? {
        browser.leftoverOwner(of: window, projects: book.projects.map(\.id))
    }

    /// `confirmed` is asked only about a window that is linked here. The first press changes nothing.
    func toggleBinding(_ captured: Window, confirmed: (Window, UUID) -> Bool) throws -> String {
        manualGeneration &+= 1
        prune()
        let current = canonical(captured)
        guard current.stillFocused() else { throw Problem.noWindow }
        let action = try Self.linkAction(for: current, in: book.active, group: group)
        guard action != .unlink else {
            guard confirmed(current, book.active) else {
                return Self.linkedAlready(app: current.appName, here: active.name)
            }
            return try unlinkHere(current)
        }
        try linkHere(current) { current.stillFocused() }
        return "\(current.appName) är nu kopplat till \(memberNames(of: current)). " + startSavingLink(of: current)
    }

    static func linkedAlready(app: String, here: String) -> String {
        "\(app) är redan kopplat till \(here). Tryck igen för att koppla loss."
    }

    /// Links the window to the active workspace, in addition to any other. An unlinked window that is the app's
    /// only one also gets the app's other saved workspaces. `confirm` runs after every blocking check.
    private func linkHere(_ window: Window, confirm: () -> Bool) throws {
        let here = book.active
        let start = (visit: visit, generation: manualGeneration)
        if let source = browser.sessionOwner(of: window), source != here { throw Problem.protectedProfile }
        guard leftoverProject(of: window) == nil else { throw Problem.projectBrowser }
        let rule = savedRule(for: window)
        if group.owner(of: window) != nil {
            try requireShareable(window)
            try Self.join(window, in: here, group: group, minimized: Self.concealed) {
                guard confirm() else { throw Problem.noWindow }
                guard visit == start.visit, manualGeneration == start.generation else { throw Problem.changed }
            }
            try group.setZone(rule?.zones[here], for: window, in: here)
        } else {
            var plan = RestoreRules.joining(rule, active: here, sole: window.soleInApplication,
                                            known: Set(book.projects.map(\.id)))
            // A window that shows a workspace's own document must not appear anywhere else.
            if plan.workspaces.count > 1, isDedicated(window) { plan = .init(workspaces: [here], zones: [:]) }
            if group.isTracked(window) {
                do { try group.settleRestored(window, read: Self.concealed) } catch { throw Problem.notVisible }
            }
            guard confirm() else { throw Problem.noWindow }
            guard visit == start.visit, manualGeneration == start.generation else { throw Problem.changed }
            try Self.adopt(window, plan: plan, active: here, group: group)
            // The user is looking at the window, so it comes first here.
            group.touch(window, in: here)
        }
        if let zone = minimizedZones.take(window, in: here, saved: rule?.zones[here]) {
            try group.setZone(zone, for: window, in: here)
        }
        if let key = linkedKey(of: window) { allowRestoring(key, in: here) }
    }

    /// A window in a hidden app is not minimized, but it is not visible either.
    static func concealed(_ window: Window) throws -> Bool {
        let minimized = try window.minimized()
        return try window.applicationConcealed() || minimized
    }

    /// Links the window that the user brought forward. That it was unlinked here before does not matter, since
    /// unlinking puts a window away and bringing it back is a new choice.
    func linkAutomatically(_ captured: Window) -> LinkOutcome {
        prune()
        let window = canonical(captured), here = book.active
        guard linksAutomatically else { return .refused(.switchedOff) }
        if let code = Self.automaticRefusal(of: window, in: here, group: group,
                                            reserved: browser.sessionOwner(of: window) != nil) { return .refused(code) }
        guard !book.projects.contains(where: {
            $0.id != here && $0.options.resources.document.map(window.represents) == true
        }) else { return .refused(.otherDocument) }
        manualGeneration &+= 1
        do { try linkHere(window) { window.stillFocused() } }
        catch Problem.projectBrowser {
            if let project = leftoverProject(of: window), group.owner(of: window) == nil {
                group.remember(window, in: [project])
            }
            return .refused(.projectBrowser)
        } catch { return Self.automaticOutcome(of: error) }
        return .linked(automaticNotice(window, saving: startSavingLink(of: window, brief: true)))
    }

    /// The same on every workspace, and reads nothing.
    static func automaticRefusal<Handle: AnyObject>(
        of window: Handle, in active: UUID, group: WindowGroup<Handle>, reserved: Bool
    ) -> LinkRefusalCode? {
        if reserved { return .projectBrowser }
        if group.isPinned(window) { return .pinned }
        return group.isMember(window, of: active) ? .alreadyLinked : nil
    }

    /// A window that is still on its way out of the Dock, or an app that is slow to answer, deserves another try.
    static func automaticOutcome(of error: Error) -> LinkOutcome {
        switch error as? Problem {
        case .noWindow, .notVisible, .changed: .retry(.noAnswer)
        case .dedicated: .refused(.otherDocument)
        default: .refused(.failed)
        }
    }

    /// Reprise has put this unlinked window away, so it is in view only if the user has brought it back.
    func wasPutAway(_ captured: Window) -> Bool {
        let window = canonical(captured)
        return group.isTracked(window) && group.owner(of: window) == nil
            && (!group.unowned(window) || visibility.claims(window))
    }

    /// Closing a window leaves its handle behind until something looks.
    func forgetClosed(in app: NSRunningApplication) {
        group.pruneClosed { $0.belongs(to: app) && $0.closed }
    }

    /// One short line. A link that cannot be saved says so at once.
    private func automaticNotice(_ window: Window, zone: Int? = nil, saving: String) -> String {
        "\(window.appName) är kopplat till \(active.name)" + (zone.map { ", zon \($0 + 1)" } ?? "") + "."
            + (saving.isEmpty ? "" : " " + saving)
    }

    /// Links an unlinked window to every workspace in the plan.
    static func adopt<Handle: AnyObject>(
        _ handle: Handle, plan: RestoreRules.Plan, active: UUID, group: WindowGroup<Handle>
    ) throws {
        guard let owner = plan.workspaces.contains(active) ? active
                : plan.workspaces.min(by: { $0.uuidString < $1.uuidString }),
              group.owner(of: handle) == nil, !group.isTracked(handle) || group.unowned(handle)
        else { throw Problem.changed }
        try group.recover(handle, in: owner, pin: false)
        do {
            for id in plan.workspaces where id != owner { try group.setShared(handle, with: id, true, in: owner) }
            for (id, zone) in plan.zones { try group.setZone(zone, for: handle, in: id) }
        } catch {
            group.detach(handle)
            throw error
        }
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
        guard group.isMember(window, of: book.active), !group.isPinned(window) else { throw Problem.pinned }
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
        placements.remove { $0.same(as: current) }
        if let key = linkedKey(of: current) { allowRestoring(key, in: target) }
        try forgetLink(of: current, in: source)
        return startSavingLink(of: current)
    }

    func canRecoverBrowser(_ candidate: Window) -> Bool {
        browser.canReview(candidate, project: book.active) && unclaimedBrowser(candidate)
    }

    private func unclaimedBrowser(_ candidate: Window) -> Bool {
        BrowserRecoveryGate.isUnclaimed(candidate, among: group.linked) { $0.sameApplication(as: $1) }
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
              try !window.applicationConcealed() else { throw Problem.changed }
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

    /// `remembering` also hides unlinked windows.
    /// Use it only for a switch that the user started. `awaiting` names the apps whose saved link includes the
    /// workspace and has not been looked at since Reprise started. Their unlinked windows stay in view, and the
    /// pass that follows the switch links them.
    func select(_ id: UUID, input: PlacementInput? = nil, timing: SwitchTiming = SwitchTiming(),
                remembering: Bool = false, awaiting: Set<pid_t> = []) throws -> Bool {
        var next = book
        try next.select(id)
        return try transition(next, input: input, timing: timing, remembering: remembering, awaiting: awaiting)
    }

    /// Nothing here is saved. An unlinked window is hidden and does not return with any workspace.
    private func rememberOpenWindows(awaiting: Set<pid_t>) {
        let open = Window.openWindows()
        // Windows of an app that Reprise is opening are linked, and if needed hidden, by that request.
        let arrived = open.found.filter { window in
            !isArriving(window.application)
                && Self.takesAlong(pid: window.application.processIdentifier, awaiting: awaiting)
        }.map(canonical)
        let found = Self.takenAlong(arrived, group: group) { $0.applicationCanBeHidden }
        Self.leaveAlone(allBut: found, group: group) { window in open.silent.contains { window.belongs(to: $0) } }
        silentApps = open.silent.count + (open.complete ? 0 : 1)
        for window in found {
            Self.remember(window, session: browserProject(of: window), group: group)
        }
    }

    /// Unlinked windows that are out of view already need no request to their app, and those of an app that did
    /// not answer get no more.
    static func leaveAlone<Handle: AnyObject>(allBut found: [Handle], group: WindowGroup<Handle>,
                                              silent: (Handle) -> Bool) {
        group.setAside { window in silent(window) || !found.contains { $0 === window } }
    }

    /// A window whose app still waits for its saved link here is not hidden as unlinked. Hidden, its app would be
    /// passed over, and the window would stay away from the very workspace that it is saved on.
    static func takesAlong(pid: pid_t, awaiting: Set<pid_t>) -> Bool { !awaiting.contains(pid) }

    /// Finder is never hidden as an app, so an unlinked Finder window would go to the Dock by itself, and no
    /// workspace would bring it back. A switch leaves such a window in view until it has a place.
    static func takenAlong<Handle: AnyObject>(_ found: [Handle], group: WindowGroup<Handle>,
                                              hideable: (Handle) -> Bool) -> [Handle] {
        found.filter { group.hasPlace($0) || hideable($0) }
    }

    /// An unlinked window has no workspace, unless it is a project's own Edge window or has been given one.
    static func remember<Handle: AnyObject>(_ window: Handle, session: UUID?, group: WindowGroup<Handle>) {
        guard group.owner(of: window) == nil else { return }
        if let session { return group.remember(window, in: [session]) }
        if group.hasPlace(window) { return }
        group.remember(window, in: [])
    }

    /// Shows every unlinked window that Reprise has hidden and stops remembering them. One that cannot be
    /// shown now returns when Reprise quits.
    func forgetRemembered() {
        try? Self.reveal(in: book.active, group: group) {
            try visibility.transition(group: group, from: book.active, to: book.active) { excluded in
                try group.transitionBatched(
                    to: book.active, excluding: excluded, read: { try $0.minimizedForSwitch() },
                    begin: { try $0.beginMinimized($1) }, write: { try $0.setMinimized($1) }, commit: {})
            }
        }
        group.forgetRemembered()
    }

    static func reveal<Handle: AnyObject>(in id: UUID, group: WindowGroup<Handle>, apply: () throws -> Void) throws {
        let windows = group.unlinked
        guard !windows.isEmpty else { return }
        for window in windows { group.remember(window, in: [id]) }
        try apply()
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
        // Unlinked windows stay in view instead of being hidden without a workspace to return to.
        group.moveRemembered(from: removing, to: next.active)
        return next
    }

    // Keep only aggregate timing for the latest attempted workspace change.
    private func transition(
        _ candidate: ProjectBook, removing: UUID? = nil,
        input: PlacementInput? = nil, timing: SwitchTiming = SwitchTiming(), remembering: Bool = false,
        awaiting: Set<pid_t> = []
    ) throws -> Bool {
        let start = (revision, visit)
        let input = input ?? .capture()
        let next = try Self.prepareTransition(candidate, removing: removing, group: group, timing: timing,
                                              closed: Window.closedCheck(), current: { (revision, visit) == start })
        let changed = next.active != book.active
        silentApps = 0
        if changed, remembering, linksAutomatically, Window.trusted {
            timing.measure(.preparation) { rememberOpenWindows(awaiting: awaiting) }
            guard (revision, visit) == start else { throw Problem.changed }
        }
        do {
            let focus = try performTransition(next, timing: timing, input: input)
            let focused = focus.settled
            if changed {
                // The report covers the switch itself. Optional placement starts afterwards.
                lastSwitch = timing.report(focused ? .completed : .focusFailed)
                sharedPlacementFailed = false
                var zones = ZoneOutcome()
                // Zones do not wait for focus. An app that has not answered as frontmost yet used to keep every
                // window of the workspace out of its zone. Each window is still checked by itself before it is
                // moved, and new input stops the placement.
                if SwitchOutcome.placesZones(after: focus) {
                    zones = placeSharedWindows(input: input)
                } else if hasSharedZones(in: next.active) {
                    zones.skipped = true
                    sharedPlacementFailed = true
                }
                switchOutcome = SwitchOutcome(focus: focus, zones: zones)
            } else if remembering, focused {
                // The user chose the workspace that is already active.
                placeBack(input: input)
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
    private func performTransition(_ next: ProjectBook, timing: SwitchTiming,
                                   input: PlacementInput) throws -> SwitchOutcome.Focus {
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
        replacedZones = []
        skippedWindows = group.skipped.count + silentApps
        if !linksAutomatically { group.forgetRemembered() }
        return timing.measure(.focus) {
            SwitchFocus.restore(
                group.present(in: next.active),
                uninterrupted: { input.unchanged },
                attempt: { try $0.focusForSwitch(input) },
                confirmed: { $0.switchFocusReading() },
                // The activation is a request. Only the read is repeated, within `SwitchFocus.patience`.
                again: SwitchFocus.bounded()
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
        let matches = group.linked.filter { $0.represents(document: file) }
        guard let only = matches.first else { return nil }
        guard matches.count == 1, group.owner(of: only) == book.active else { throw Problem.wrongOwner }
        return only
    }

    /// Shows every window that Reprise has hidden, before it quits. Also returns those that came back, so that the
    /// next start can put them away again.
    /// `missed` counts why other linked windows are not among them.
    func releaseForQuit() -> (remaining: Int, revealed: [HiddenWindow], links: [NotedLink], missed: [NoteGap]) {
        prune()
        var missed: [NoteGap] = []
        // Pinned windows and the projects' own Edge are never linked again by themselves.
        let plans = group.linked.compactMap { window -> (window: Window, plan: RestoreRules.Plan)? in
            guard let sharing = sharing(for: window) else { return nil }
            guard !sharing.pinned, !sharing.reserved else {
                missed.append(sharing.pinned ? .pinned : .projectBrowser)
                return nil
            }
            return (window, .init(workspaces: sharing.workspaces.union([sharing.owner]), zones: sharing.zones))
        }
        func planned(_ window: Window) -> RestoreRules.Plan? { plans.first { $0.window === window }?.plan }
        func noted(_ found: [(window: Window, noted: [HiddenWindow])]) -> [(noted: [HiddenWindow], plan: RestoreRules.Plan)] {
            found.compactMap { item in planned(item.window).map { (item.noted, $0) } }
        }
        let before = ManagedWindow.visibleSurfaces()
        let hidden = group.all.filter {
            !group.isPinned($0) && (visibility.claims($0) || !group.unowned($0)) && (try? Self.concealed($0)) == true
        }
        let shown = ManagedWindow.identities(plans.map(\.window).filter { window in
            !hidden.contains { $0 === window }
        }, inView: true)
        let remaining = release()
        // The window server and the app can both be late here, so what the app says about being hidden is not asked.
        // A noted window that never appears is not found by the next start.
        let revealed = hidden.filter { (try? $0.minimized()) == false }
        let back = ManagedWindow.identities(revealed, besides: before)
        let entries = noted(shown.found) + noted(back.found), links = NotedLink.list(entries)
        let linkedHidden = hidden.filter { planned($0) != nil }.count
        let linkedBack = back.found.filter { planned($0.window) != nil }.count
        missed += shown.missing + Array(repeating: .outOfView, count: linkedHidden - linkedBack)
        missed += entries.filter { entry in !entry.noted.contains { number in links.contains { $0.window == number } } }
            .map { _ in .otherLinks }
        return (remaining, Array(Set(back.found.flatMap(\.noted))), links, missed)
    }

    /// The dial's items, also with linked apps that have no window here. Asks no app.
    func dialItems(_ items: [DialItem], saved: RestoreService = .shared) -> [DialItem] {
        // A window of an app without any open window is not open here either.
        let open = ManagedWindow.processesWithOpenWindows()
        let shown = items.map { item in
            item.id != active.id ? item : item.inView { handle in
                (handle as? Window).flatMap { open?.contains($0.application.processIdentifier) } ?? true
            }
        }
        let isolated = LinkedCopies.isolated()
        let items = isolated.isEmpty ? shown : shown.map { item in
            var next = item
            for index in next.windows.indices {
                guard let pid = (next.windows[index].handle as? Window)?.application.processIdentifier,
                      isolated.contains(pid) else { continue }
                next.windows[index].ownKey = DialApp.key(appKey: nil, pid: pid, isolated: isolated)
            }
            return next
        }
        guard let rules = try? saved.store.load(), !rules.isEmpty else { return items }
        var running: [AppKey: Bool] = [:]
        return items.map { item in
            item.adding(rules, running: { app in
                if let known = running[app.appKey] { return known }
                let now = !LinkedCopies.running(for: app).isEmpty
                running[app.appKey] = now
                return now
            }, removed: { wasRemoved($0.appKey, from: item.id) })
        }
    }

    /// The apps that are open now, for the row above the dial. `items` are what `dialItems` returned.
    func openApps(_ items: [DialItem]) -> [DialApp] {
        let open = ManagedWindow.processesWithOpenWindows(), isolated = LinkedCopies.isolated()
        // Several windows count as pinned only if the app has no other.
        let windows = items.flatMap(\.windows).filter { !$0.closed }
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> DialApp? in
            guard app.activationPolicy == .regular, !app.isTerminated, app != .current else { return nil }
            let pid = app.processIdentifier, appKey = AppKey.forProcess(app)
            let key = DialApp.key(appKey: appKey, pid: pid, isolated: isolated)
            let entry = appKey.flatMap { AppIcons.shared.entry(for: $0) }
            let known = windows.filter { $0.key == key }
            var refusal: DialRefusal? = isolated.contains(pid) ? .project : nil
            if refusal == nil, !known.isEmpty, known.allSatisfy(\.pinned),
               ManagedWindow.ordinaryWindows(in: app)?.allSatisfy({ group.isPinned(canonical($0)) }) != false {
                refusal = .pinned
            }
            return DialApp(key: key, name: app.localizedName ?? entry?.name ?? "App", bundleID: app.bundleIdentifier,
                           icon: entry?.icon ?? app.icon, process: app,
                           dimmed: isOutOfView(app, open: open), refusal: refusal, appKey: appKey)
        }
        return DialApp.arranged(apps)
    }

    /// No window in view, and none that Reprise has put away for another workspace.
    private func isOutOfView(_ app: NSRunningApplication, open: Set<pid_t>?) -> Bool {
        guard let open, !open.contains(app.processIdentifier) else { return false }
        return !group.linked.contains { $0.belongs(to: app) && (!group.unowned($0) || visibility.claims($0)) }
    }

    /// Links windows to a workspace that is not active. Nothing changes in view now. A switch there shows them.
    func linkAway(_ captured: [Window], to target: UUID) throws -> String {
        guard target != active.id, let name = workspaceName(target), !captured.isEmpty else { throw Problem.changed }
        prune()
        let windows = captured.map(canonical).filter { !group.isPinned($0) }
        guard !windows.isEmpty else { throw Problem.pinnedEverywhere }
        // Every check that can block comes before the first change.
        for window in windows { try requireRestorable(window) }
        manualGeneration &+= 1
        for window in windows {
            try Self.linkAway(window, to: target, active: active.id, zone: savedRule(for: window)?.zones[target], group: group)
            minimizedZones.forget(window, in: target)
            if let key = linkedKey(of: window) { allowRestoring(key, in: target) }
        }
        let saving = windows.map { startSavingLink(of: $0, brief: true) }.first { !$0.isEmpty }
        return Self.linkedAwayMessage(app: windows[0].appName, to: name) + (saving.map { " " + $0 } ?? "")
    }

    static func linkedAwayMessage(app: String, to name: String) -> String {
        "\(app) är kopplat till \(name) och visas när du byter dit."
    }

    static func linkAway<Handle: AnyObject>(_ handle: Handle, to target: UUID, active: UUID, zone: SharedZone?,
                                            group: WindowGroup<Handle>) throws {
        guard !group.isMember(handle, of: target) else { return }
        if let owner = group.owner(of: handle) {
            try group.setShared(handle, with: target, true, in: owner, away: true)
        } else {
            try group.recover(handle, in: target, sharedWith: [])
        }
        if let zone { try group.setZone(zone, for: handle, in: target) }
    }

    /// Links an app without a window to a workspace, by its saved link alone. A window comes when the user goes there.
    func linkApp(_ app: LinkApp, name: String, to target: UUID, hadRule: Bool) throws -> String {
        guard let workspace = workspaceName(target) else { throw Problem.changed }
        try confirmCatalogue()
        try autoLink.commit(app, live: .init(workspaces: [target], zones: [:]), removed: [], hadRule: hadRule,
                            known: Set(book.projects.map(\.id)), absorbLegacy: isSoleInstalled(app.appKey))
        allowRestoring(app.appKey, in: target)
        return Self.linkedAwayMessage(app: name, to: workspace)
    }

    func savedApp(_ key: AppKey) throws -> LinkApp? {
        try autoLink.rule(for: key, legacyFallback: isSoleInstalled(key))?.app
    }

    /// Ends the link of these windows to any workspace. In the active one they are put away.
    func unlink(_ captured: [Window], from target: UUID) throws -> String {
        guard let name = workspaceName(target) else { throw Problem.changed }
        prune()
        let windows = captured.map(canonical).filter { group.isMember($0, of: target) }
        guard !windows.isEmpty else { throw Problem.changed }
        manualGeneration &+= 1
        guard target != active.id else { return try windows.map(unlinkHere)[windows.count - 1] }
        var siblings = false
        for window in windows {
            try Self.unlinkAway(window, from: target, group: group)
            if group.owner(of: window) == nil { pendingLinks.cancel(window) }
            minimizedZones.forget(window, in: target)
            siblings = try forgetLink(of: window, in: target)
        }
        let last = windows[windows.count - 1]
        return Self.unlinkedMessage(app: last.appName, here: name, siblings: siblings,
                                    others: sharing(for: last) == nil ? "" : memberNames(of: last))
    }

    /// The window stays as it is. One that no workspace shows any more is remembered, so that quitting brings it back.
    static func unlinkAway<Handle: AnyObject>(_ handle: Handle, from target: UUID, group: WindowGroup<Handle>) throws {
        guard try group.unlink(handle, from: target) else { throw Problem.changed }
        if group.owner(of: handle) == nil, !group.hasPlace(handle) { group.remember(handle, in: []) }
    }

    /// Ends the saved link of an app that has no window in the workspace.
    func unlinkApp(_ key: AppKey, name: String, from target: UUID) throws -> String {
        guard let workspace = workspaceName(target) else { throw Problem.changed }
        try autoLink.remove(key, from: target, excluding: true, legacyFallback: isSoleInstalled(key))
        removedLinks[target, default: []].insert(key)
        return Self.unlinkedMessage(app: name, here: workspace, siblings: false, others: "")
    }

    /// The window that the user used last. An app lists its main window first.
    func latest(of windows: [Window]) -> Window? {
        let open = windows.filter { !group.isPinned(canonical($0)) }
        return open.first { (try? $0.minimized()) == false } ?? open.first
    }

    /// Windows to link when the whole app is linked to a workspace. Those the user has minimized stay in the Dock, unless
    /// there is no other.
    func toShow(_ windows: [Window]) -> [Window] {
        let open = windows.filter { !group.isPinned(canonical($0)) }
        let ready = open.filter { (try? $0.minimized()) == false || group.owner(of: canonical($0)) != nil }
        return ready.isEmpty ? Array(open.prefix(1)) : ready
    }

    /// The app's windows that are linked to the workspace.
    func windows(of app: NSRunningApplication, in workspace: UUID) -> [Window] {
        group.members(in: workspace).filter { $0.belongs(to: app) }
    }

    /// A window that is pinned or belongs to a project's own Edge, and is in view here.
    func standingWindow(of app: NSRunningApplication) -> Window? {
        prune()
        return group.visibleWindows(in: active.id).first { $0.belongs(to: app) }
    }

    /// The user chose this window in the dial, so a switch there focuses it first.
    func prefer(_ window: Window, in workspace: UUID) {
        if group.visibleWindows(in: workspace).contains(where: { $0 === window }) { group.touch(window, in: workspace) }
    }

    /// Focuses a window that was chosen by the user, also from the Dock. False if it is gone or not linked here.
    func bringForward(_ window: Window) -> Bool {
        guard !window.closed else { return false }
        return (try? focus(window)) != nil
    }

    /// Linked to the active workspace, or pinned.
    func staysHere(_ window: Window) -> Bool {
        let window = canonical(window)
        return group.isMember(window, of: active.id) || group.isPinned(window)
    }

    /// Hides windows that were hidden when Reprise last quit, in the same way as a switch would. Windows that
    /// belong here are left alone, and quitting brings the others back again.
    func hideAgain(_ captured: [Window]) {
        prune()
        let windows = Self.putAwayAgain(captured.map(canonical), active: active.id, group: group) {
            $0.applicationCanBeHidden
        }
        for window in windows { Self.remember(window, session: browserProject(of: window), group: group) }
        // One app that refuses must not keep the others in view.
        for app in Self.byApplication(windows) {
            Self.hide(app, in: active.id, group: group, visibility: visibility) { only, excluded in
                try group.transitionBatched(
                    to: active.id, excluding: excluded, only: only, read: { try $0.minimizedForSwitch() },
                    begin: { try $0.beginMinimized($1) }, write: { try $0.setMinimized($1) }, commit: {})
            }
        }
        manualGeneration &+= 1
    }

    /// What may be put away outside a switch. Never a window that belongs here, and, as in a switch, never an
    /// unlinked window of an app that is not hidden as a whole. See `takenAlong`.
    static func putAwayAgain<Handle: AnyObject>(_ windows: [Handle], active: UUID, group: WindowGroup<Handle>,
                                                hideable: (Handle) -> Bool) -> [Handle] {
        takenAlong(windows.filter { !group.isMember($0, of: active) && !group.isPinned($0) }, group: group,
                   hideable: hideable)
    }

    static func byApplication<Handle: WorkspaceAppWindow>(_ windows: [Handle]) -> [[Handle]] {
        windows.reduce(into: []) { groups, window in
            if let index = groups.firstIndex(where: { $0[0].sameApplication(as: window) }) { groups[index].append(window) }
            else { groups.append([window]) }
        }
    }

    /// Hides only these windows. One that cannot be hidden stays in view until the next switch.
    static func hide<Handle: WorkspaceAppWindow>(
        _ windows: [Handle], in active: UUID, group: WindowGroup<Handle>, visibility: WorkspaceVisibility<Handle>,
        dock: (Set<ObjectIdentifier>, Set<ObjectIdentifier>) throws -> Void
    ) {
        let strays = windows.filter { !group.isPresent($0, in: active) }
        guard !strays.isEmpty else { return }
        // They come from no particular workspace.
        try? visibility.transition(group: group, from: UUID(), to: active, only: strays) { excluded in
            try dock(Set(strays.map(ObjectIdentifier.init)), excluded)
        }
    }

    func release() -> Int {
        manualGeneration &+= 1
        prune()
        return visibility.release() + group.releaseAll(read: { try $0.minimized() }, write: { try $0.setMinimized($1) })
    }

    /// Returns a notice if the window was linked, or if its zone could not be saved.
    @discardableResult
    func place(_ window: Window, in placement: ZoneDrag.Placement) throws -> String? {
        let handle = canonical(window)
        guard allowed(handle) else { throw Problem.wrongOwner }
        let display = screen(for: placement.destination)
        let input = PlacementInput.capture()
        try linkingAnyway(handle, zone: placement.destination, input: input) {
            try apply([(handle, placement.destination)], dragStart: placement.undoFrame, input: input)
        }
        group.touch(handle, in: book.active)
        let index = display.flatMap {
            placement.template.frames(in: $0.visibleFrame).firstIndex(of: placement.destination)
        }
        return keepZone(index, of: handle, template: placement.template, display: display)
    }

    /// The user chose this workspace for the window. If only the zone is refused, the window is linked all the same and
    /// the error says what did not fit. A click meanwhile means that the user is doing something else.
    private func linkingAnyway(_ window: Window, zone: CGRect, input: PlacementInput, _ work: () throws -> Void) throws {
        do { try work() } catch let problem as Problem
            where [.unsupported, .partialPlacement, .retryPlacement].contains(problem) {
            guard input.unchanged, !group.isPinned(window), browser.sessionOwner(of: window) == nil else { throw problem }
            let link: String
            if group.isMember(window, of: book.active) {
                link = "\(window.appName) är fortfarande kopplat till \(active.name)."
            } else {
                guard linksAutomatically, (try? linkHere(window) { !window.closed }) != nil else { throw problem }
                link = automaticNotice(window, saving: startSavingLink(of: window, brief: true))
            }
            throw ZoneMisfit.explain(app: window.appName, link: link, frame: try? window.frame(), zone: zone,
                                     canUndo: problem == .retryPlacement)
        }
    }

    /// The window is already in the zone. Remembers it for this workspace and links the window here if needed.
    private func keepZone(_ index: Int?, of window: Window, template: ZoneTemplate, display: NSScreen?) -> String? {
        let here = book.active
        guard let index, let key = display?.repriseKey, !group.isPinned(window),
              // A quick layout keeps its own proportions whatever the workspace's layout becomes.
              let zone = SharedZone(display: key, template: template, index: index,
                                    fixed: template != active.template(for: key)) else { return nil }
        let isNew = !group.isMember(window, of: here)
        do {
            if isNew {
                guard linksAutomatically else { return nil }
                try linkHere(window) { !window.closed }
            }
            replacedZones.append((window, here, group.zone(of: window, in: here)))
            try group.setZone(zone, for: window, in: here)
        } catch Problem.projectBrowser {
            return nil
        } catch {
            return "\(window.appName) placerades men kopplades inte. " + error.localizedDescription
        }
        guard isNew else { return saveZone(zone, of: window, in: here) }
        return automaticNotice(window, zone: index, saving: startSavingLink(of: window, brief: true, placed: [here]))
    }

    /// Returns a notice only if the zone could not be saved.
    private func saveZone(_ zone: SharedZone?, of window: Window, in workspace: UUID) -> String? {
        // A pending save reads the current state when it commits.
        pendingLinks.place(window, in: workspace)
        guard !pendingLinks.contains(window), let key = linkedKey(of: window), LinkPolicy.allows(key.bundleID)
        else { return nil }
        do {
            if try autoLink.setZone(zone, for: key, in: workspace, legacyFallback: isSoleInstalled(key)) { return nil }
            _ = startSavingLink(of: window, brief: true, placed: [workspace])
            return nil
        } catch { return AutoLinkFailure.notUpdated.rawValue }
    }

    typealias ZoneSelection = ZoneCommand<Window, NSScreen>

    func zoneSelection(for window: Window?, generation: UInt64) -> ZoneSelection? {
        guard let window, allowed(window), let frame = try? window.frame(),
              let display = screen(for: frame) else { return nil }
        return ZoneSelection(window: window, display: display, generation: generation,
                             frame: frame, visit: visit, revision: revision, area: display.visibleFrame,
                             project: active.id, template: active.template(for: display.repriseKey))
    }

    @discardableResult
    func place(_ selection: ZoneSelection, zone: Int, generation: UInt64,
               input: PlacementInput = .capture()) throws -> String? {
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
        try linkingAnyway(current, zone: destination, input: input) {
            try apply([(current, destination)]) { window, prior in
                // Never adopt a later move as the starting point for the approved command.
                guard prior == selection.frame, window.stillFocused(), input.unchanged,
                      self.screen(for: prior) === display, display.visibleFrame == selection.area,
                      selection.matches(visit: self.visit, revision: self.revision, generation: generation)
                else { throw Problem.changed }
            }
        }
        group.touch(current, in: book.active)
        return keepZone(zone, of: current, template: selection.template, display: display)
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
        let current = group.members(in: book.active).filter { window in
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
        let notices = zip(current, order.indices).compactMap {
            keepZone($1, of: $0, template: template, display: display)
        }
        // The text can say that the window was linked, or that it was not. Which is not known here.
        if let notice = notices.first { linkNotice?(notice, .neutral) }
        return order.result(eligible: current.count)
    }

    private func apply(_ targets: [(Window, CGRect)], dragStart: CGRect? = nil,
                       input: PlacementInput = .capture(),
                       verify: (Window, CGRect) throws -> Void = { _, _ in }) throws {
        manualGeneration &+= 1
        replacedZones = []
        do {
            let frames = try placements.apply(targets, dragStart: dragStart, allowed: allowed,
                                              reachable: reachable, canWrite: { Window.trusted && input.unchanged },
                                              verify: verify)
            for (target, frame) in zip(targets, frames) { reached.note(target.0, target: target.1, frame: frame) }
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
            for entry in replacedZones where group.isMember(entry.window, of: entry.workspace) {
                try? group.setZone(entry.zone, for: entry.window, in: entry.workspace)
                if let notice = saveZone(entry.zone, of: entry.window, in: entry.workspace) { linkNotice?(notice, .warning) }
            }
            replacedZones = []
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
        var plan: RestoreRules.Plan { .init(workspaces: workspaces.union([owner]), zones: zones) }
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
        /// The window is linked elsewhere. The active workspace starts to show it as well.
        case join
    }

    static func linkAction<Handle: AnyObject>(
        for handle: Handle, in active: UUID, group: WindowGroup<Handle>
    ) throws -> LinkAction {
        guard let owner = group.owner(of: handle) else { return .link }
        guard !group.isPinned(handle) else { throw owner == active ? Problem.pinned : Problem.pinnedEverywhere }
        return group.isMember(handle, of: active) ? .unlink : .join
    }

    /// Adds the active workspace to a linked window. `minimized` must be a fresh read that also covers a hidden
    /// app. `confirm` runs last, after every blocking read.
    static func join<Handle: AnyObject>(
        _ handle: Handle, in active: UUID, group: WindowGroup<Handle>,
        minimized: (Handle) throws -> Bool, confirm: () throws -> Void
    ) throws {
        guard try linkAction(for: handle, in: active, group: group) == .join else { throw Problem.changed }
        do { try group.settleRestored(handle, read: minimized) } catch { throw Problem.notVisible }
        try confirm()
        guard try linkAction(for: handle, in: active, group: group) == .join,
              let owner = group.owner(of: handle) else { throw Problem.changed }
        try group.setShared(handle, with: active, true, in: owner)
    }

    /// Ends the link to the active workspace only and minimizes the window. It stays open.
    private func unlinkHere(_ window: Window) throws -> String {
        let here = active
        guard try group.unlink(window, from: here.id) else { throw Problem.changed }
        placements.remove { $0.same(as: window) }
        minimizedZones.forget(window, in: here.id)
        // Save first. The window has left the workspace whatever happens next.
        let saved = Result { try forgetLink(of: window, in: here.id) }
        let minimized = (try? group.putAway(window, read: { try $0.minimized() },
                                            write: { try $0.setMinimized($1) })) != nil
        return Self.unlinkedMessage(app: window.appName, here: here.name, siblings: try saved.get(),
                                    others: sharing(for: window) == nil ? "" : memberNames(of: window),
                                    minimized: minimized)
    }

    /// The user has minimized a window. Ends its link to the active workspace, but unlike the link command it may
    /// be linked here again as soon as the user brings it forward.
    func unlinkMinimized(_ matches: (Window) -> Bool,
                         blocked: (NSRunningApplication) -> Bool) throws -> MinimizedOutcome {
        let here = active
        guard linksAutomatically, let window = group.members(in: here.id).first(where: matches) else { return .ignored }
        // Another look follows once Reprise has finished with the app.
        guard !blocked(window.application) else { return .waiting }
        if let outcome = Self.minimizedOutcome(
            of: window, in: here.id, group: group, reserved: browser.sessionOwner(of: window) != nil,
            ended: window.applicationEnded, minimized: { try? window.minimized() },
            hidden: { try? window.applicationConcealed() }
        ) { return outcome }
        guard book.active == here.id else { return .ignored }
        return .unlinked(try unlinkAway(window))
    }

    /// The window is in the Dock or its app is hidden.
    func unlinkAway(_ window: Window) throws -> String {
        let here = active
        manualGeneration &+= 1
        let zone = try Self.unlinkMinimized(window, from: here.id, group: group,
                                            inDock: (try? window.minimized()) == true)
        placements.remove { $0.same(as: window) }
        if group.owner(of: window) == nil { pendingLinks.cancel(window) }
        let siblings = try forgetLink(of: window, in: here.id, excluding: false)
        minimizedZones.keep(zone, of: window, in: here.id, saved: savedRule(for: window)?.zones[here.id])
        return Self.unlinkedMessage(app: window.appName, here: here.name, siblings: siblings,
                                    others: sharing(for: window) == nil ? "" : memberNames(of: window))
    }

    /// Windows linked here that are neither in view nor put away by Reprise. An app that does not answer is asked
    /// once in the look, and its other windows are left unread.
    func linkedOutOfView(_ pass: WindowScan.Pass<Window> = Window.pass()) -> [Window] {
        Self.outOfView(in: active.id, group: group,
                       reserved: { window in
                           browser.sessionOwner(of: window) != nil || visibility.claims(window)
                               || pass.check(window) { window.closed }
                       },
                       concealed: { window in pass.ask(window) { try Self.concealed(window) } })
    }

    static func outOfView<Handle: AnyObject>(
        in active: UUID, group: WindowGroup<Handle>, reserved: (Handle) -> Bool, concealed: (Handle) -> Bool?
    ) -> [Handle] {
        group.members(in: active).filter {
            !group.isPinned($0) && group.unowned($0) && !reserved($0) && concealed($0) == true && group.unowned($0)
        }
    }

    /// Any linked window of the app in this workspace, whether or not it is in view.
    func hasWindow(of app: NSRunningApplication, in workspace: UUID) -> Bool {
        prune()
        return group.members(in: workspace).contains { $0.belongs(to: app) }
    }

    /// Takes a window out of the Dock or shows its app. Raises and activates nothing.
    func bringOut(_ window: Window) throws {
        if try window.applicationConcealed() { try window.setApplicationHidden(false, members: [window]) }
        if try window.minimized() { try window.setMinimized(false) }
    }

    /// Links a window that the user has asked for by app, wherever it was. It is brought into view first, and the
    /// link is made only once it is there.
    func linkShown(_ captured: Window, focus: Bool) throws -> String {
        let text = try showAndLink(captured, focus: focus)
        hideOthers(of: canonical(captured))
        return text
    }

    /// As above for all of an app's windows. Only the first one has to succeed, since the link belongs to the app.
    func linkShown(_ windows: [Window]) throws -> String {
        guard let main = windows.first else { throw Problem.noWindow }
        let text = try showAndLink(main, focus: false)
        for window in windows.dropFirst() { _ = try? showAndLink(window, focus: false) }
        hideOthers(of: canonical(main))
        return text
    }

    /// Showing an app also shows its windows from other workspaces.
    private func hideOthers(of window: Window) {
        hideAgain(group.all.filter { $0 !== window && $0.sameApplication(as: window) })
    }

    private func showAndLink(_ captured: Window, focus: Bool) throws -> String {
        prune()
        let window = canonical(captured)
        guard !group.isPinned(window) else { throw Problem.pinnedEverywhere }
        try requireRestorable(window)
        try bringOut(window)
        if focus { try window.focus() }
        if !group.isMember(window, of: active.id) {
            manualGeneration &+= 1
            try linkHere(window) { (try? Self.concealed(window)) == false }
        } else {
            // Reprise no longer has to bring it back.
            try? group.settleRestored(window, read: Self.concealed)
        }
        return automaticNotice(window, saving: startSavingLink(of: window, brief: true))
    }

    /// A menu row for one of several workspaces.
    func endSharingHere(_ window: Window, from source: UUID) throws -> String {
        guard source == book.active else { throw Problem.changed }
        manualGeneration &+= 1
        guard window.stillFocused() else { throw Problem.noWindow }
        return try unlinkHere(window)
    }

    static func unlinkedMessage(app: String, here: String, siblings: Bool, others: String,
                                minimized: Bool = true) -> String {
        "\(app) är inte längre kopplat till \(here)."
            + (others.isEmpty ? "" : " Det finns kvar på \(others).")
            + (siblings ? " Appens andra fönster är fortfarande kopplade här." : "")
            + (minimized ? "" : " Fönstret kunde inte minimeras.")
    }

    /// Every blocking check before a window may appear in more workspaces.
    private func requireShareable(_ window: Window) throws {
        guard browser.sessionOwner(of: window) == nil else { throw Problem.protectedProfile }
        guard leftoverProject(of: window) == nil else { throw Problem.projectBrowser }
        guard !isDedicated(window) else { throw Problem.dedicated }
    }

    private func isDedicated(_ window: Window) -> Bool {
        book.projects.contains { $0.options.resources.document.map(window.represents) == true }
    }

    private func requireSharingMember(_ window: Window, source: UUID, target: UUID) throws {
        guard source == book.active, group.isMember(window, of: source),
              book.projects.contains(where: { $0.id == target }) else { throw Problem.changed }
        guard !group.isPinned(window) else { throw Problem.pinned }
    }

    /// Focus and profile checks can block. Repeat the process-local checks right before a change.
    private func confirmSharing(_ window: Window, source: UUID, target: UUID,
                                visit: UUID, generation: UInt64) throws {
        guard window.stillFocused() else { throw Problem.noWindow }
        guard self.visit == visit, manualGeneration == generation else { throw Problem.changed }
        try requireSharingMember(window, source: source, target: target)
    }

    /// Returns what happened to the saved link, or nothing if there is none to update.
    @discardableResult
    func setSharing(_ window: Window, with target: UUID, _ enabled: Bool, from source: UUID) throws -> String {
        manualGeneration &+= 1
        let start = (visit: visit, generation: manualGeneration)
        try requireSharingMember(window, source: source, target: target)
        guard source != target else { throw Problem.changed }
        if enabled { try requireShareable(window) }
        try confirmSharing(window, source: source, target: target,
                           visit: start.visit, generation: start.generation)
        try group.setShared(window, with: target, enabled, in: source)
        guard enabled else {
            try forgetLink(of: window, in: target)
            return ""
        }
        minimizedZones.forget(window, in: target)
        if let key = linkedKey(of: window) { allowRestoring(key, in: target) }
        return startSavingLink(of: window)
    }

    /// Stores a choice for later switches. Never moves the window now.
    @discardableResult
    func setSharedZone(_ zone: SharedZone?, for window: Window, in target: UUID, from source: UUID) throws -> String {
        manualGeneration &+= 1
        let start = (visit: visit, generation: manualGeneration)
        try requireSharingMember(window, source: source, target: target)
        try confirmSharing(window, source: source, target: target,
                           visit: start.visit, generation: start.generation)
        try group.setZone(zone, for: window, in: target)
        return saveZone(zone, of: window, in: target) ?? ""
    }

    /// Reads only process-local state.
    private func hasSharedZones(in project: UUID) -> Bool {
        group.members(in: project).contains {
            group.zone(of: $0, in: project) != nil
        }
    }

    /// The user has moved or resized this window by hand and let go of it.
    func noteHandMove(_ captured: Window) {
        let window = canonical(captured)
        guard group.isMember(window, of: active.id), let frame = try? window.frame() else { return }
        handMoves.note(window, frame: frame)
    }

    /// Puts the linked windows of the active workspace back in their zones without a switch: when the screens have
    /// changed, and when the user chooses the workspace that is already active. A window that is still where the
    /// user left it after moving it by hand stays there. False if something remains to be placed: a zone was
    /// refused, the user did something meanwhile, or a window with a zone here is not in view yet.
    @discardableResult
    func placeAgain(input: PlacementInput = .capture()) -> Bool {
        guard Window.trusted else { return false }
        prune()
        return placeBack(input: input)
    }

    /// Keeps the user's own placement undo, and what the latest switch reported about its zones.
    @discardableResult
    private func placeBack(input: PlacementInput) -> Bool {
        let earlier = sharedPlacementFailed
        defer { sharedPlacementFailed = earlier }
        sharedPlacementFailed = false
        placementWaits = false
        placeSharedWindows(input: input, history: PlacementHistory(), keepingHandMoves: true)
        return !sharedPlacementFailed && !placementWaits && input.unchanged
    }

    /// The switch has already committed, so a failure here never undoes it. Minimized or hidden windows,
    /// disconnected displays and layouts with another structure are skipped without any write. Returns what
    /// happened to each window with a zone here, in counts.
    @discardableResult
    private func placeSharedWindows(input: PlacementInput, only: [Window]? = nil,
                                    history: PlacementHistory<Window>? = nil,
                                    keepingHandMoves: Bool = false) -> ZoneOutcome {
        let history = history ?? placements
        let project = active
        var outcome = ZoneOutcome()
        // Placement never bumps manualGeneration itself. A new value means a later user action.
        let start = (revision, visit, manualGeneration)
        func current() -> Bool {
            (revision, visit, manualGeneration) == start && active == project
        }
        var prepared: [ObjectIdentifier: PreparedZone] = [:]
        var targets: [(Window, CGRect)] = []
        for window in group.members(in: project.id) where only?.contains(where: { $0 === window }) != false {
            guard let zone = group.zone(of: window, in: project.id) else { continue }
            guard input.unchanged else {
                outcome.interrupted = true
                return outcome
            }
            guard placeableShared(window, in: project.id) else {
                placementWaits = true
                outcome.waiting += 1
                continue
            }
            guard let frame = try? window.frame(), let origin = screen(for: frame) else {
                outcome.refused += 1
                continue
            }
            // The same window can have a zone on another display in each workspace.
            guard let display = NSScreen.screens.first(where: { $0.repriseKey == zone.display }) else {
                outcome.unusable += 1
                continue
            }
            let area = display.visibleFrame
            guard let target = zone.destination(display: zone.display, template: project.template(for: zone.display),
                                                area: area) else {
                outcome.unusable += 1
                continue
            }
            guard !Self.settled(frame, target), !reached.holds(window, target: target, frame: frame) else {
                outcome.inPlace += 1
                continue
            }
            guard !(keepingHandMoves && handMoves.holds(window, frame: frame)) else {
                outcome.keptByHand += 1
                continue
            }
            // The reads above can block. Never prepare a choice that changed meanwhile.
            guard current(), group.zone(of: window, in: project.id) == zone else {
                sharedPlacementFailed = true
                outcome.refused += 1
                return outcome
            }
            prepared[ObjectIdentifier(window)] = PreparedZone(zone: zone, frame: frame, from: origin,
                                                              display: display, area: area)
            targets.append((window, target))
        }
        guard !targets.isEmpty else { return outcome }
        guard input.unchanged else {
            outcome.interrupted = true
            return outcome
        }
        do {
            try applyZones(targets, prepared: prepared, history: history, project: project.id, input: input,
                           current: current)
            outcome.placed += targets.count
        } catch {
            sharedPlacementFailed = true
            // New input stops every write, which is not an app that refused its zone.
            guard input.unchanged else {
                outcome.interrupted = true
                return outcome
            }
            // One app that refuses its zone must not keep the others out of theirs.
            guard targets.count > 1 else {
                outcome.refused += 1
                return outcome
            }
            for target in targets {
                guard input.unchanged, current() else {
                    outcome.interrupted = true
                    return outcome
                }
                do {
                    try applyZones([target], prepared: prepared, history: history, project: project.id, input: input,
                                   current: current)
                    outcome.placed += 1
                } catch { outcome.refused += 1 }
            }
        }
        return outcome
    }

    private struct PreparedZone {
        let zone: SharedZone
        let frame: CGRect
        let from: NSScreen
        let display: NSScreen
        let area: CGRect
    }

    /// A method, not a local function: older Swift 6 compilers reject the captured windows' screens there.
    private func applyZones(_ targets: [(Window, CGRect)], prepared: [ObjectIdentifier: PreparedZone],
                            history: PlacementHistory<Window>, project: UUID,
                            input: PlacementInput, current: @escaping @MainActor () -> Bool) throws {
        let frames = try history.apply(targets, allowed: allowed, reachable: reachable,
                             canWrite: { Window.trusted && input.unchanged && current() }) { window, prior in
            guard let expected = prepared[ObjectIdentifier(window)], prior == expected.frame,
                  self.placeableShared(window, in: project),
                  self.screen(for: prior) === expected.from, NSScreen.screens.contains(expected.display),
                  expected.display.visibleFrame == expected.area,
                  // Last, because placeableShared performs blocking reads.
                  self.group.zone(of: window, in: project) == expected.zone,
                  current(), input.unchanged
            else { throw Problem.changed }
        }
        for (target, frame) in zip(targets, frames) { reached.note(target.0, target: target.1, frame: frame) }
    }

    /// Apps may round a frame by a point or two. Do not move such a window at every switch.
    private static func settled(_ frame: CGRect, _ target: CGRect) -> Bool {
        abs(frame.minX - target.minX) <= 2 && abs(frame.minY - target.minY) <= 2
            && abs(frame.width - target.width) <= 2 && abs(frame.height - target.height) <= 2
    }

    private func placeableShared(_ window: Window, in project: UUID) -> Bool {
        group.isMember(window, of: project) && !group.isPinned(window)
            && group.unowned(window) && allowed(window)
            && (try? window.minimized()) == false && (try? window.applicationConcealed()) == false
    }
}

// MARK: - Durable links

extension Desktop {
    /// The window has already left the workspace. Neither focus nor a saved link brings it back there. The app's
    /// saved link stays if another of its windows is still linked there, and then the result is true.
    /// Without `excluding`, the window may be linked there again by coming forward.
    @discardableResult
    private func forgetLink(of window: Window, in workspace: UUID, excluding: Bool = true) throws -> Bool {
        // A project's own Edge window says nothing about the ordinary Edge, in either direction.
        guard browser.sessionOwner(of: window) == nil else { return false }
        guard !group.linked.contains(where: {
            $0 !== window && group.isMember($0, of: workspace) && !$0.closed && sameApp($0, window)
                && browser.sessionOwner(of: $0) == nil
        }) else { return true }
        guard let key = linkedKey(of: window) else { throw AutoLinkFailure.notRemoved }
        if excluding { removedLinks[workspace, default: []].insert(key) }
        // Unsupported apps are never saved, so an unreadable list does not concern them.
        if LinkPolicy.allows(key.bundleID) {
            do { try autoLink.remove(key, from: workspace, excluding: excluding, legacyFallback: isSoleInstalled(key)) }
            catch { throw AutoLinkFailure.notRemoved }
        }
        return false
    }

    private func isSoleInstalled(_ key: AppKey) -> Bool {
        !key.isLegacy && ResumeRunner.soleKey(for: key.bundleID) == key
    }

    /// The other spelling of a removal exists only for a single known installation.
    private func counterpart(of key: AppKey, among removed: Set<AppKey>, soleLocation: String?) -> AppKey? {
        guard !removed.isEmpty, key.isLegacy || removed.contains(.legacy(key.bundleID)) else { return nil }
        let sole = soleLocation.map { AppKey(bundleID: key.bundleID, location: $0) }
            ?? ResumeRunner.soleKey(for: key.bundleID)
        if key.isLegacy { return sole }
        return sole == key ? .legacy(key.bundleID) : nil
    }

    func wasRemoved(_ key: AppKey, from project: UUID, soleLocation: String? = nil) -> Bool {
        guard let removed = removedLinks[project], !removed.isEmpty else { return false }
        if removed.contains(key) { return true }
        return counterpart(of: key, among: removed, soleLocation: soleLocation).map(removed.contains) ?? false
    }

    /// Only a new explicit link lifts the block.
    func allowRestoring(_ key: AppKey, in project: UUID, soleLocation: String? = nil) {
        guard var removed = removedLinks[project] else { return }
        removed.remove(key)
        if let other = counterpart(of: key, among: removed, soleLocation: soleLocation) { removed.remove(other) }
        removedLinks[project] = removed.isEmpty ? nil : removed
    }

    private func workspaceName(_ id: UUID) -> String? { book.projects.first { $0.id == id }?.name }

    private func process(of window: Window) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { window.belongs(to: $0) }
    }

    /// Nil for a project's own Edge window, which has the same identifier as the ordinary Edge.
    private func linkedKey(of window: Window) -> AppKey? {
        browser.sessionOwner(of: window) == nil ? window.appKey : nil
    }

    /// Nil if the app is not saved or the list cannot be read. Saving reports an unreadable list.
    private func savedRule(for window: Window) -> DurableLink? {
        guard let key = linkedKey(of: window), LinkPolicy.allows(key.bundleID),
              window.application.bundleURL.map(LinkPolicy.isStandardLocation) == true else { return nil }
        return try? autoLink.rule(for: key, legacyFallback: isSoleInstalled(key))
    }

    private func sameApp(_ first: Window, _ second: Window) -> Bool {
        guard let key = linkedKey(of: first) else { return first.sameApplication(as: second) }
        return key == linkedKey(of: second)
    }

    static func listed(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " och " + last
    }

    /// In the user's order.
    private func memberNames(of window: Window) -> String {
        guard let live = sharing(for: window) else { return active.name }
        return Self.listed(book.projects.filter { live.includes($0.id) }.map(\.name))
    }

    /// Saves the window's app with its live workspaces and zones. Only the app's identity is checked, off the
    /// main thread, so the user may switch workspace meanwhile. Returns the feedback to show immediately.
    /// `brief` reports only what the user has to know, also when the save has finished.
    private func startSavingLink(of window: Window, brief: Bool = false, placed: Set<UUID> = []) -> String {
        func sessionOnly(_ reason: LinkRefusal) -> String {
            "Gäller tills Reprise avslutas" + (brief ? "." : ". \(reason.text).")
        }
        // A zone can change without anything else in the group changing.
        recordChanged?()
        guard let state = sharing(for: window), let app = process(of: window) else { return sessionOnly(.ended) }
        if let reason = LinkRefusal.check(
            pinned: state.pinned, reserved: state.reserved, bundleID: app.bundleIdentifier,
            regular: app.activationPolicy == .regular,
            standardLocation: app.bundleURL.map(LinkPolicy.isStandardLocation) == true
        ) { return sessionOnly(reason) }
        guard let id = app.bundleIdentifier, let url = app.bundleURL else { return sessionOnly(.unsupported) }
        let key = AppKey.forBundle(bundleID: id, url: url)
        let sole = isSoleInstalled(key)
        let hadRule: Bool
        do { hadRule = try autoLink.rule(for: key, legacyFallback: sole) != nil }
        catch { return "Kopplingen sparades inte. " + error.localizedDescription }

        let token = pendingLinks.begin(window, placed: placed)
        let name = window.appName, plan = state.plan, pid = app.processIdentifier
        Task { @MainActor [weak self] in
            // A newer save of the same window covers this one.
            guard self?.pendingLinks.isLatest(window, token) == true else { return }
            let captured = try? await ResumeSignature.run {
                try ResumeSignature.captureLink(bundleID: id, at: url, pid: pid)
            }
            guard let self else { return }
            let placed = self.pendingLinks.placed(window)
            guard self.pendingLinks.finish(window, token) else { return }
            // Save first: optional chaining would skip the save itself without a listener.
            let notice = self.finishSavingLink(of: window, name: name, captured: captured, linked: plan,
                                               placed: placed, hadRule: hadRule, absorbLegacy: sole, brief: brief)
            // An unsaved link still holds until Reprise quits, so it is a warning and not a failure.
            if let notice { self.linkNotice?(notice.text, notice.saved ? .done : .warning) }
        }
        return brief ? "" : "Sparar kopplingen…"
    }

    /// No suspension from here on, so an unlink or a move comes entirely before or after the save. `linked` is
    /// what the user chose, in case the window or app has closed during the check.
    private func finishSavingLink(of window: Window, name: String, captured: LinkApp?, linked: RestoreRules.Plan,
                                  placed: Set<UUID>, hadRule: Bool, absorbLegacy: Bool,
                                  brief: Bool) -> (text: String, saved: Bool)? {
        let unsaved = "Kopplingen för \(name) sparades inte. "
        guard let captured else { return (unsaved + LinkRefusal.signature.text + ".", false) }
        let state = sharing(for: window)
        guard state?.pinned != true else { return (unsaved + LinkRefusal.pinned.text + ".", false) }
        // Another copy may have appeared while the signature was being checked.
        let sole = absorbLegacy && isSoleInstalled(captured.appKey)
        let removed = Set(removedLinks.keys.filter { wasRemoved(captured.appKey, from: $0) })
        let live = state?.plan ?? linked.removing(removed)
        do {
            try confirmCatalogue()
            let known = Set(book.projects.map(\.id))
            try autoLink.commit(captured, live: live, placed: placed, removed: removed, hadRule: hadRule,
                                known: known, absorbLegacy: sole)
            guard !brief, state != nil else { return nil }
            return ("Kopplingen för \(name) är sparad på \(memberNames(of: window)).", true)
        } catch { return (unsaved + error.localizedDescription, false) }
    }

    /// Any workspace counts. A second window of a linked app is never adopted.
    func linkedWindow(in app: NSRunningApplication) -> Window? {
        prune()
        return group.linked.first { $0.belongs(to: app) }
    }

    /// The same exclusions as manual sharing. Document checks can block on another process.
    private func requireRestorable(_ window: Window) throws {
        guard browser.sessionOwner(of: window) == nil else { throw Problem.protectedProfile }
        guard leftoverProject(of: window) == nil else { throw Problem.projectBrowser }
        guard !isDedicated(window) else { throw Problem.dedicated }
    }

    /// Links without raising, activating, revealing or moving. `verify` runs after every blocking
    /// read. A failure leaves no partial link.
    func restoreLink(_ captured: Window, plan: RestoreRules.Plan, verify: () throws -> Void) throws {
        let window = canonical(captured)
        guard Window.trusted, group.owner(of: window) == nil else { throw Problem.alreadyLinked }
        try requireRestorable(window)
        if group.isTracked(window) {
            do { try group.settleRestored(window, read: Self.concealed) } catch { throw Problem.notVisible }
        }
        try verify()
        guard plan.workspaces.isSubset(of: Set(book.projects.map(\.id))), unclaimedBrowser(window)
        else { throw Problem.changed }
        try Self.adopt(window, plan: plan, active: active.id, group: group)
        manualGeneration &+= 1
    }

    /// Links a window that was linked when Reprise quit, without showing or moving it. Its app may have others.
    /// `unlinked` holds the workspaces where each saved app has been unlinked, as `unlinkedWorkspaces` gives them.
    func restoreNoted(_ captured: Window, plan: RestoreRules.Plan,
                      unlinked: [AppKey: Set<UUID>] = [:]) -> NotedLinks<Window>.Outcome {
        let window = canonical(captured)
        // Whatever the user has done with it since the start stands.
        guard group.owner(of: window) == nil, !group.isPinned(window), (try? requireRestorable(window)) != nil
        else { return .skipped }
        let key = linkedKey(of: window)
        let plan = Self.notedPlan(plan, known: Set(book.projects.map(\.id)), key: key, unlinked: unlinked) {
            wasRemoved($0, from: $1)
        }
        guard !plan.workspaces.isEmpty else { return .skipped }
        do {
            if group.isTracked(window) { try group.settleRestored(window, read: Self.concealed) }
            try confirmCatalogue()
            try Self.adopt(window, plan: plan, active: active.id, group: group)
        } catch { return .later }
        manualGeneration &+= 1
        return .linked
    }

    /// What a window gets of the links that were noted for it. A removed workspace is left out, and so is one
    /// where its app has been unlinked since: the record is older than that choice when Reprise did not quit in
    /// order. While a window of the app is linked to a workspace, the app is not unlinked there.
    static func notedPlan(_ plan: RestoreRules.Plan, known: Set<UUID>, unlinked: Set<UUID>,
                          removed: (UUID) -> Bool) -> RestoreRules.Plan {
        plan.removing(plan.workspaces.filter { !known.contains($0) || unlinked.contains($0) || removed($0) })
    }

    static func notedPlan(_ plan: RestoreRules.Plan, known: Set<UUID>, key: AppKey?, unlinked: [AppKey: Set<UUID>],
                          removed: (AppKey, UUID) -> Bool) -> RestoreRules.Plan {
        var excluded = key.flatMap { unlinked[$0] } ?? []
        if let key, !key.isLegacy, let legacy = unlinked[.legacy(key.bundleID)],
           ResumeRunner.soleKey(for: key.bundleID) == key {
            excluded.formUnion(legacy)
        }
        return notedPlan(plan, known: known, unlinked: excluded) { workspace in
            key.map { removed($0, workspace) } == true
        }
    }

    /// Nothing if the list cannot be read.
    func unlinkedWorkspaces() -> [AppKey: Set<UUID>] {
        Dictionary(((try? autoLink.store.load()) ?? []).map { ($0.key, $0.excluded) }, uniquingKeysWith: { $0.union($1) })
    }

    /// Links windows that Reprise itself has put away while they were unlinked, by their handles. They stay out of
    /// view, unless they belong here. The first one gets the saved zones.
    func restoreAway(_ captured: [Window], plan: RestoreRules.Plan, verify: () throws -> Void) throws {
        let windows = captured.map(canonical)
        guard Window.trusted, !windows.isEmpty, windows.allSatisfy({ group.owner(of: $0) == nil })
        else { throw Problem.alreadyLinked }
        for window in windows { try requireRestorable(window) }
        try verify()
        guard plan.workspaces.isSubset(of: Set(book.projects.map(\.id))) else { throw Problem.changed }
        try Self.adoptAway(windows, plan: plan, active: active.id, group: group)
        manualGeneration &+= 1
        guard plan.workspaces.contains(active.id) else { return }
        for window in windows {
            try Self.showHere(window, in: active.id, group: group, visibility: visibility) { only, excluded in
                try group.transitionBatched(
                    to: active.id, excluding: excluded, only: only, read: { try $0.minimizedForSwitch() },
                    begin: { try $0.beginMinimized($1) }, write: { try $0.setMinimized($1) }, commit: {})
            }
        }
    }

    /// Unlinked windows of the app that Reprise itself has put away and that are still out of view, for example
    /// since a switch before their saved link had been looked at. One that the user has brought back is linked like
    /// any other window that comes forward.
    func putAwayWindows(of app: NSRunningApplication) -> [Window] {
        group.unlinked.filter {
            $0.belongs(to: app) && !$0.closed && wasPutAway($0) && (try? Self.concealed($0)) == true
        }
    }

    /// Processes with a linked window. Asks no app.
    func linkedProcesses() -> Set<pid_t> { Set(group.linked.map(\.application.processIdentifier)) }

    /// Links every window in view of an app whose saved link names one workspace only, so that no window has to be
    /// chosen for it. Without raising, showing or moving anything. The first window, the one in front, gets the
    /// saved zone. Either every window is linked or none is. Returns the linked windows.
    func restoreSeveral(_ captured: [Window], plan: RestoreRules.Plan, verify: () throws -> Void) throws -> [Window] {
        prune()
        guard Window.trusted, let workspace = plan.workspaces.first, plan.workspaces.count == 1,
              captured.allSatisfy(unclaimedBrowser) else { throw Problem.alreadyLinked }
        let windows = captured.map(canonical).filter { (try? requireRestorable($0)) != nil }
        // The user may have linked one of them meanwhile. That choice stands, and the others follow by themselves.
        guard !windows.isEmpty, windows.allSatisfy({ group.owner(of: $0) == nil }) else { throw Problem.alreadyLinked }
        for window in windows where group.isTracked(window) {
            do { try group.settleRestored(window, read: Self.concealed) } catch { throw Problem.notVisible }
        }
        try verify()
        guard book.projects.contains(where: { $0.id == workspace }) else { throw Problem.changed }
        _ = try Self.adoptAll(windows, plan: plan, active: workspace, group: group)
        manualGeneration &+= 1
        return windows
    }

    // MARK: The record of linked windows

    /// The window has this number, as a record or a look in view has shown.
    func noteNumber(_ noted: HiddenWindow, of captured: Window) {
        let window = canonical(captured)
        numbers.removeAll { $0.window === window }
        numbers.append((window, noted))
    }

    /// The numbers of these windows, for those that are in view and can be told from every other window. Asks
    /// their apps once.
    func numbersInView(of captured: [Window]) -> [(window: Window, noted: HiddenWindow)] {
        let found = Window.numbersInView(of: captured.map(canonical))
        for item in found { noteNumber(item.noted, of: item.window) }
        return found
    }

    /// The linked windows with their workspaces and zones, as the record holds them. Pinned windows and the
    /// projects' own Edge are never linked again by themselves and are left out. With `looking`, linked windows
    /// without a known number are looked for among the windows in view, which asks their apps. A window that has not
    /// been seen alone in view since it was linked is left out, and gets its links from its app's saved link.
    func recordedLinks(looking: Bool) -> [NotedLink] {
        numbers.removeAll { !group.isTracked($0.window) || $0.window.applicationEnded }
        let plans = group.linked.compactMap { window -> (window: Window, plan: RestoreRules.Plan)? in
            guard let sharing = sharing(for: window), !sharing.pinned, !sharing.reserved else { return nil }
            return (window, sharing.plan)
        }
        if looking, Window.trusted {
            let unknown = plans.map(\.window).filter { window in !numbers.contains { $0.window === window } }
            if !unknown.isEmpty { numbers += Window.numbersInView(of: unknown) }
        }
        return NotedLink.list(plans.compactMap { item in
            numbers.first { $0.window === item.window }.map { (noted: [$0.noted], plan: item.plan) }
        })
    }

    /// Changes whenever a window is linked or unlinked, or gets or loses a zone. Asks no app.
    var linkState: [LinkState] {
        Self.byArrival(group).compactMap { window in
            sharing(for: window).map { LinkState(window: ObjectIdentifier(window), plan: $0.plan, kept: !$0.pinned && !$0.reserved) }
        }
    }

    /// The linked windows in the order that they became known. Focus moves a window first among the linked ones,
    /// and that alone must not look like a change of links.
    static func byArrival<Handle: AnyObject>(_ group: WindowGroup<Handle>) -> [Handle] {
        group.linked.map { (window: $0, serial: group.serial(of: $0)) }.sorted { $0.serial < $1.serial }.map(\.window)
    }

    struct LinkState: Equatable {
        let window: ObjectIdentifier
        let plan: RestoreRules.Plan
        let kept: Bool
    }

    /// Like `adopt`, but keeps the obligation to bring the window back from the Dock.
    static func adoptAway<Handle: AnyObject>(
        _ handle: Handle, plan: RestoreRules.Plan, active: UUID, group: WindowGroup<Handle>
    ) throws {
        guard let owner = plan.workspaces.contains(active) ? active
                : plan.workspaces.min(by: { $0.uuidString < $1.uuidString }) else { throw Problem.changed }
        try group.recover(handle, in: owner, sharedWith: plan.workspaces.subtracting([owner]))
        for (id, zone) in plan.zones where plan.workspaces.contains(id) { try group.setZone(zone, for: handle, in: id) }
    }

    /// Several windows of one app. Each keeps the obligation to be brought back. Only the first gets the saved
    /// zones, so that the others are not laid on top of it.
    static func adoptAway<Handle: AnyObject>(
        _ handles: [Handle], plan: RestoreRules.Plan, active: UUID, group: WindowGroup<Handle>
    ) throws {
        for (index, handle) in handles.enumerated() {
            try adoptAway(handle, plan: index == 0 ? plan : .init(workspaces: plan.workspaces, zones: [:]),
                          active: active, group: group)
        }
    }

    /// Brings one window of the active workspace back into view. Hides nothing.
    static func showHere<Handle: WorkspaceAppWindow>(
        _ window: Handle, in active: UUID, group: WindowGroup<Handle>, visibility: WorkspaceVisibility<Handle>,
        dock: (Set<ObjectIdentifier>, Set<ObjectIdentifier>) throws -> Void
    ) throws {
        try visibility.transition(group: group, from: active, to: active) { excluded in
            try dock([ObjectIdentifier(window)], excluded)
        }
    }

    /// Links every window of an app that Reprise has opened for `home`. The main window comes first and gets
    /// everything saved. The others belong to `home` until Reprise quits. If the user has moved on, windows that do
    /// not belong to the active workspace are hidden. Returns the main window.
    func linkReopened(_ captured: [Window], plan: RestoreRules.Plan, home: UUID,
                      verify: () throws -> Void) throws -> Window {
        prune()
        // The user may have linked one of them already. That choice stands.
        guard Window.trusted, plan.workspaces.contains(home), captured.allSatisfy(unclaimedBrowser)
        else { throw Problem.alreadyLinked }
        let windows = captured.map(canonical).filter { (try? requireRestorable($0)) != nil }
        try verify()
        let main = try Self.takeHome(windows, plan: plan, home: home, active: active.id, group: group,
                                     visibility: visibility) { only, excluded in
            try group.transitionBatched(
                to: active.id, excluding: excluded, only: only, read: { try $0.minimizedForSwitch() },
                begin: { try $0.beginMinimized($1) }, write: { try $0.setMinimized($1) }, commit: {})
        }
        manualGeneration &+= 1
        return main
    }

    /// `dock` handles the windows that cannot be hidden together with their app. A window that cannot be hidden at
    /// all keeps its links and stays in view until the next switch.
    static func takeHome<Handle: WorkspaceAppWindow>(
        _ windows: [Handle], plan: RestoreRules.Plan, home: UUID, active: UUID, group: WindowGroup<Handle>,
        visibility: WorkspaceVisibility<Handle>, dock: (Set<ObjectIdentifier>, Set<ObjectIdentifier>) throws -> Void
    ) throws -> Handle {
        let main = try adoptAll(windows, plan: plan, active: home, group: group)
        hide(windows, in: active, group: group, visibility: visibility, dock: dock)
        return main
    }

    func isHere(_ window: Window) -> Bool { group.isMember(window, of: active.id) }

    /// Either every window is linked or none is.
    static func adoptAll<Handle: AnyObject>(
        _ windows: [Handle], plan: RestoreRules.Plan, active: UUID, group: WindowGroup<Handle>
    ) throws -> Handle {
        guard let main = windows.first else { throw Problem.noWindow }
        var adopted: [Handle] = []
        do {
            for window in windows {
                try adopt(window, plan: window === main ? plan : .init(workspaces: [active], zones: [:]),
                          active: active, group: group)
                adopted.append(window)
            }
        } catch {
            adopted.forEach { group.detach($0) }
            throw error
        }
        group.touch(main, in: active)
        return main
    }

    /// Moves the window to its zone here. Keeps the user's own placement undo. False if it has to be tried again.
    func placeReopened(_ window: Window, input: PlacementInput) -> Bool {
        let earlier = sharedPlacementFailed
        defer { sharedPlacementFailed = earlier }
        sharedPlacementFailed = false
        placeSharedWindows(input: input, only: [window], history: PlacementHistory())
        return !sharedPlacementFailed && input.unchanged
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
        for handle in group.members(in: active.id) where !group.isPinned(handle) {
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
        guard group.isMember(handle, of: active.id), !group.isPinned(handle),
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
                  group.isMember(window, of: review.project), !group.isPinned(window),
                  group.unowned(window), allowed(window), window.alive,
                  (try? window.minimized()) == false, (try? window.applicationConcealed()) == false,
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
        for window in group.members(in: project) {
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

    /// Only an unlinked window can join a handoff, and never a project's own Edge window.
    func requireAgentEligible(_ window: Window) throws {
        guard Window.trusted else { throw Problem.noPermission }
        if let problem = AgentProblem.rejection(owner: group.owner(of: canonical(window)),
                                                active: book.active, browser: browserProject(of: window) != nil) { throw problem }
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
                  (try? window.minimized()) == false, (try? window.applicationConcealed()) == false
            else { throw Problem.changed }
        }
        for move in moves { try requireAgentEligible(move.window) }
        for move in moves { try group.recover(move.window, in: project, pin: false) }
    }
}

// MARK: - Assistant control

/// Called only by `AssistantControl`, which has checked the request and paused the automatic links.
extension Desktop {
    /// Windows linked in this run. Reads only process-local state.
    func assistantMembers(in project: UUID) -> [(bundleID: String?, name: String, zone: SharedZone?)] {
        group.members(in: project).filter { !$0.applicationEnded && browser.sessionOwner(of: $0) == nil }
            .map { ($0.application.bundleIdentifier, $0.appName, group.zone(of: $0, in: project)) }
    }

    /// The assistant still consumes bundle IDs. Keep this projection local to its read API.
    struct AssistantLink {
        let link: DurableLink
        var key: String { link.app.bundleID.lowercased() }
        var app: LinkApp { link.app }
        var workspaces: Set<UUID> { link.workspaces }
        var zones: [UUID: SharedZone] { link.zones }
        var excluded: Set<UUID> { link.excluded }
    }

    func assistantLinks() throws -> [AssistantLink] { try autoLink.store.load().map(AssistantLink.init) }

    /// Saves the link at once, like a link that the user makes. Without a `zone`, a zone saved earlier remains.
    func saveAssistantLink(_ app: LinkApp, in project: UUID, zone: SharedZone?) throws {
        let known = Set(book.projects.map(\.id))
        guard known.contains(project) else { throw Problem.changed }
        let sole = isSoleInstalled(app.appKey)
        let hadRule = try autoLink.rule(for: app.appKey, legacyFallback: sole) != nil
        try autoLink.commit(app, live: .init(workspaces: [project], zones: zone.map { [project: $0] } ?? [:]),
                            placed: zone == nil ? [] : [project], removed: [], hadRule: hadRule, known: known,
                            absorbLegacy: sole)
        allowRestoring(app.appKey, in: project)
    }

    /// A bundle-only assistant request cannot choose between installations.
    private func assistantKey(_ bundleID: String) throws -> AppKey {
        if let key = ResumeRunner.soleKey(for: bundleID) { return key }
        let id = bundleID.lowercased()
        var keys = Set(try assistantLinks().filter { $0.key == id }.map(\.app.appKey))
        // Session-only links can have a location outside the application folders.
        keys.formUnion(group.linked.compactMap { linkedKey(of: $0) }.filter { $0.bundleID.lowercased() == id })
        guard keys.count <= 1 else { throw Problem.changed }
        return keys.first ?? .legacy(bundleID)
    }

    /// Takes back a link that was just saved, when no window could be shown.
    func forgetAssistantLink(_ bundleID: String, in project: UUID) throws {
        let key = try assistantKey(bundleID)
        try autoLink.remove(key, from: project, excluding: false, legacyFallback: isSoleInstalled(key))
    }

    /// Every ordinary window in view, with its place in the active workspace. Titles are never read.
    func assistantWindows() -> (found: [AssistantWindow], unanswered: [String]) {
        prune()
        let scan = Window.openWindows(), here = active.id
        let found = scan.found.compactMap { captured -> AssistantWindow? in
            let window = canonical(captured)
            guard let frame = try? window.frame() else { return nil }
            return AssistantWindow(window: window, linked: group.isMember(window, of: here),
                                   pinned: group.isPinned(window), zone: group.zone(of: window, in: here), frame: frame)
        }
        return (found, scan.silent.map { $0.localizedName ?? $0.bundleIdentifier ?? "?" })
    }

    /// Links the app's latest window, or a certain one, by the same rules as a drag in the dial. In the active
    /// workspace it is brought into view first. Elsewhere nothing changes in view. Without a `zone`, the saved one
    /// applies. Nil only if the app has no ordinary window at all.
    func linkAssistantWindow(_ wanted: Window? = nil, of app: NSRunningApplication, in project: UUID,
                             zone: SharedZone? = nil) throws -> Window? {
        prune()
        guard Window.trusted, let id = app.bundleIdentifier else { throw Problem.noPermission }
        let chosen: Window
        if let wanted {
            guard wanted.belongs(to: app), !wanted.closed else { throw Problem.noWindow }
            chosen = canonical(wanted)
        } else if let member = group.members(in: project).first(where: {
            $0.belongs(to: app) && browser.sessionOwner(of: $0) == nil
        }) { chosen = member } else {
            guard let windows = Window.ordinaryWindows(in: app) else {
                throw AssistantFailure(AppDelegate.unanswered(app.localizedName ?? id))
            }
            guard let window = latest(of: windows) ?? windows.first else { return nil }
            chosen = canonical(window)
        }
        // A pinned window is already in view everywhere.
        guard !group.isPinned(chosen) else { return chosen }
        if project == active.id { _ = try linkShown(chosen, focus: false) }
        else if !group.isMember(chosen, of: project) { _ = try linkAway([chosen], to: project) }
        let saved = wanted == nil ? savedRule(for: chosen)?.zones[project] : nil
        if let zone = zone ?? saved { try group.setZone(zone, for: chosen, in: project) }
        return chosen
    }

    /// Puts the windows in their zones, the first one in front. `all` also covers the workspace's other windows, as
    /// after a new layout. The user can take it back with Ångra placering.
    func placeAssistantWindows(_ windows: [Window], all: Bool, input: PlacementInput) {
        let earlier = sharedPlacementFailed
        defer { sharedPlacementFailed = earlier }
        placeSharedWindows(input: input, only: all ? nil : windows)
        for window in windows.reversed() where input.unchanged { try? window.raise() }
    }

    func setAssistantZone(_ zone: SharedZone?, of window: Window, in project: UUID) throws {
        let window = canonical(window)
        guard group.isMember(window, of: project) else { return }
        try group.setZone(zone, for: window, in: project)
    }

    /// The window may have been linked since the assistant read the list.
    func assistantZone(of window: Window, in project: UUID) -> SharedZone? {
        group.zone(of: canonical(window), in: project)
    }

    /// Ends an app's links to one workspace. In the active one its windows are minimized, as when the user unlinks
    /// them. `excluding` also keeps the app from being linked there automatically. With `only`, just those windows.
    func unlinkAssistantApp(_ bundleID: String, from project: UUID, excluding: Bool, only: [Window]? = nil) throws {
        let key = try assistantKey(bundleID), only = only?.map(canonical)
        manualGeneration &+= 1
        for window in group.members(in: project) where !group.isPinned(window) && linkedKey(of: window) == key
            && only?.contains(where: { $0 === window }) != false {
            if project == book.active { guard try group.unlink(window, from: project) else { continue } }
            else { try Self.unlinkAway(window, from: project, group: group) }
            placements.remove { $0.same(as: window) }
            minimizedZones.forget(window, in: project)
            if group.owner(of: window) == nil { pendingLinks.cancel(window) }
            if project == book.active {
                try? group.putAway(window, read: { try $0.minimized() }, write: { try $0.setMinimized($1) })
            }
        }
        // Single windows leave the app's saved link as it is.
        guard only == nil else { return }
        if excluding { removedLinks[project, default: []].insert(key) }
        try autoLink.remove(key, from: project, excluding: excluding, legacyFallback: isSoleInstalled(key))
    }

    /// The app's linked windows in one workspace, each with its zone. Pinned windows are left out, as when unlinking.
    func assistantLinkedWindows(of bundleID: String, in project: UUID) -> [(window: Window, zone: SharedZone?)] {
        guard let key = try? assistantKey(bundleID) else { return [] }
        return group.members(in: project)
            .filter { !group.isPinned($0) && linkedKey(of: $0) == key }
            .map { ($0, group.zone(of: $0, in: project)) }
    }

    func assistantIsMember(_ window: Window, of project: UUID) -> Bool { group.isMember(canonical(window), of: project) }

    /// Changes only the zone that is saved for the app, not the zones of its open windows.
    func setAssistantSavedZone(_ zone: SharedZone?, of bundleID: String, in project: UUID) throws {
        let key = try assistantKey(bundleID)
        _ = try autoLink.setZone(zone, for: key, in: project, legacyFallback: isSoleInstalled(key))
    }

    /// Changes when a placement replaces what Ångra placering would take back. An assistant's undo moves windows
    /// back only while this has the value that its own change left, so that it never takes back the user's placement.
    var assistantPlacementMark: Int { placements.recorded }

    func setAssistantZone(_ zone: SharedZone?, of bundleID: String, in project: UUID) throws {
        let key = try assistantKey(bundleID)
        for window in group.members(in: project) where linkedKey(of: window) == key {
            try group.setZone(zone, for: window, in: project)
        }
        _ = try autoLink.setZone(zone, for: key, in: project, legacyFallback: isSoleInstalled(key))
    }
}
