import AppKit
import RepriseCore
import RepriseMac

/// Live handles are deliberately process-local. Only project metadata goes to disk.
@MainActor
final class Desktop {
    typealias Window = ManagedWindow
    struct Change {
        let handle: Window
        let before: CGRect
        let after: CGRect
    }

    private let group = WindowGroup<Window>()
    let browser = ProjectBrowser()
    private let store: ProjectStore
    private(set) var revision: Int64
    private var undoProposal: (book: ProjectBook, revision: Int64)?
    var canUndoConfiguration: Bool { undoProposal?.revision == revision }
    private(set) var book: ProjectBook
    private var undo: [Change] = []
    var canUndo: Bool { !undo.isEmpty }
    var active: ProjectBook.Project { book.projects.first { $0.id == book.active }! }

    enum Problem: String, LocalizedError {
        case noWindow = "Välj först ett vanligt fönster i en annan app."
        case wrongOwner = "Det fönstret hör till en annan arbetsyta."
        case protectedProfile = "Projektets Edge-profil hör till sin egen arbetsyta."
        case inUse = "Koppla loss arbetsytans fönster innan du tar bort den."
        case incomplete = "Några fönster kunde inte återställas. Kontrollera Dock."
        case unsupported = "Appen kunde inte bekräfta placeringen. Reprise försökte återställa den."
        case noGroup = "Koppla först ett fönster på den här skärmen med Hyper + W."
        case noPermission = "Fönsterstyrning saknar åtkomst. Öppna Reprises meny för mer information."
        case externalEdit = "Projektlistan har ändrats av en annan instans. Reprise har läst in den sparade versionen. Granska den innan du fortsätter."
        case restart = "Projektlistan har ändrats. Visa alla minimerade projektfönster och starta om Reprise för att läsa in ändringen utan att blanda fönster."
        case clipboard = "Det gick inte att kopiera underlaget."
        case invalidProposal = "Förslaget är ogiltigt eller ändrar inget. Kontrollera namn, layout och format."
        case staleProposal = "Förslaget gäller en äldre version. Kopiera ett nytt underlag och försök igen."
        case activeRemoval = "Byt först till en annan arbetsyta om du vill ta bort den aktiva."
        case changed = "Arbetsytan har ändrats. Försök igen."
        var errorDescription: String? { rawValue }
    }

    init(directory: URL) throws {
        store = ProjectStore(directory: directory)
        let initial = try store.loadOrMigrate(names: ["Atlas", "Studio", "Analys", "Skriva", "Kod", "Arkiv"])
        book = initial.book
        revision = initial.revision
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
            guard group.windows(in: item.id).isEmpty else { throw Problem.inUse }
        }
    }

    func previewConfiguration(_ data: Data) throws -> ConfigurationProposal {
        let proposal: ConfigurationProposal
        do {
            proposal = try ConfigurationProposal.preview(data, in: book, revision: revision)
        } catch ConfigurationProposal.Failure.stale { throw Problem.staleProposal }
        catch { throw Problem.invalidProposal }
        try validateConfiguration(proposal.after)
        return proposal
    }

    func applyConfiguration(_ proposal: ConfigurationProposal) throws {
        guard proposal.revision == revision, proposal.before == book else { throw Problem.staleProposal }
        try validateConfiguration(proposal.after)
        try persist(proposal.after)
        undoProposal = (proposal.before, revision)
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

    func removeActive(expected: UUID) throws -> Bool {
        guard book.active == expected else { throw Problem.changed }
        prune()
        guard group.windows(in: book.active).isEmpty else { throw Problem.inUse }
        let target = book.active
        var next = book
        try next.remove(target)
        return try transition(next)
    }

    private func prune() {
        for window in group.all where window.closed { group.detach(window) }
    }

    func items() -> [DialItem] {
        prune()
        return book.projects.map { DialItem(project: $0, apps: group.windows(in: $0.id).map(\.appName)) }
    }

    private func canonical(_ window: Window) -> Window {
        group.all.first { $0 === window || $0.same(as: window) } ?? window
    }

    func allowed(_ window: Window) -> Bool {
        guard let owner = group.owner(of: canonical(window)) else { return true }
        return owner == book.active
    }

    func front() throws -> Window {
        guard Window.trusted else { throw Problem.noPermission }
        guard let app = NSWorkspace.shared.frontmostApplication else { throw Problem.noWindow }
        let current = canonical(try Window.focused(in: app))
        guard current.stillFocused() else { throw Problem.noWindow }
        return current
    }

    func rememberFocus() {
        guard !group.all.isEmpty, let current = try? front(), group.owner(of: current) == book.active else { return }
        group.touch(current)
    }

    func toggleBinding() throws -> String {
        prune()
        let current = try front()
        if let owner = group.owner(of: current) {
            guard owner == book.active else { throw Problem.wrongOwner }
            group.detach(current)
            return "\(current.appName) har kopplats loss"
        }
        if let source = browser.sessionOwner(of: current), source != book.active { throw Problem.protectedProfile }
        group.bind(current, to: book.active)
        return "\(current.appName) tillhör nu \(active.name)"
    }

    /// Capture the exact linked window when the menu opens. A delayed click cannot
    /// silently act on a different foreground window.
    func moveCandidate() -> Window? {
        guard let current = try? front(), group.owner(of: current) == book.active,
              browser.sessionOwner(of: current) == nil else { return nil }
        return current
    }

    func move(_ current: Window, from source: UUID, to target: UUID) throws {
        guard source == book.active, source != target, book.projects.contains(where: { $0.id == target }),
              group.owner(of: current) == source else { throw Problem.changed }
        guard browser.sessionOwner(of: current) == nil else { throw Problem.protectedProfile }
        guard current.stillFocused() else { throw Problem.noWindow }
        try group.move(current, from: source, to: target, read: { try $0.minimized() }, write: { window, hide in
            if hide && !window.stillFocused() { throw Problem.noWindow }
            try window.setMinimized(hide)
        })
        undo.removeAll { $0.handle.same(as: current) }
    }

    func bindProjectWindow(_ handle: Window, to id: UUID) throws {
        guard id == book.active else { throw Problem.wrongOwner }
        let window = canonical(handle)
        guard allowed(window) else { throw Problem.wrongOwner }
        let hidden = try window.minimized()
        do {
            if hidden { try window.setMinimized(false) }
            try window.raise()
        } catch {
            if hidden { try? window.setMinimized(true) }
            throw error
        }
        group.bind(window, to: id)
        group.touch(window)
    }

    func select(_ id: UUID) throws -> Bool {
        var next = book
        try next.select(id)
        return try transition(next)
    }

    // Saving is the commit point. Failure to raise a window afterwards does not undo a switch.
    private func transition(_ next: ProjectBook) throws -> Bool {
        prune()
        if !group.all.isEmpty && !Window.trusted { throw Problem.noPermission }
        try group.transition(to: next.active, read: { try $0.minimized() },
                             write: { try $0.setMinimized($1) }) {
            try persist(next)
        }
        undo = []
        let first = group.windows(in: next.active).first { (try? $0.minimized()) == false }
        guard let first else { return true }
        do { try first.raise(); return true } catch { return false }
    }

    func release() -> Int {
        prune()
        return group.releaseAll(read: { try $0.minimized() }, write: { try $0.setMinimized($1) })
    }

    func place(_ window: Window, in placement: ZoneDrag.Placement) throws {
        let handle = canonical(window)
        guard allowed(handle) else { throw Problem.wrongOwner }
        try apply([(handle, placement.destination)], dragStart: placement.undoFrame)
        group.touch(handle)
    }

    func placeFront(zone: Int) throws {
        let current = try front()
        guard allowed(current) else { throw Problem.wrongOwner }
        let frame = try current.frame()
        guard let screen = screen(for: frame) else { throw Problem.noWindow }
        let choices = active.layout.frames(in: screen.visibleFrame)
        guard choices.indices.contains(zone) else { throw Problem.noWindow }
        try apply([(current, choices[zone])])
        group.touch(current)
    }

    private func screen(for frame: CGRect) -> NSScreen? {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { $0.frame.contains(center) }
    }

    func arrange(on display: NSScreen, layout: ZoneLayout) throws {
        prune()
        rememberFocus()
        let zones = layout.frames(in: display.visibleFrame)
        let order = zones.count == 3 ? [1, 0, 2] : [0, 1]
        let current = group.windows(in: book.active).filter { handle in
            guard (try? handle.minimized()) == false, let frame = try? handle.frame() else { return false }
            return screen(for: frame) == display
        }
        guard !current.isEmpty, zones.count == order.count else { throw Problem.noGroup }
        try apply(zip(current, order).map { ($0, zones[$1]) })
    }

    private func apply(_ targets: [(Window, CGRect)], dragStart: CGRect? = nil) throws {
        var changes: [Change] = []
        do {
            for (window, target) in targets {
                let prior = try window.frame()
                let before = dragStart ?? prior
                do { try window.place(target) }
                catch {
                    if (try? window.frame()) != prior {
                        do { try window.place(prior) } catch { throw Problem.incomplete }
                    }
                    throw Problem.unsupported
                }
                // place already verified the frame. Retain the requested destination
                // for best-effort recovery if a subsequent read is unavailable.
                let actual = (try? window.frame()) ?? target
                changes.append(Change(handle: window, before: before, after: actual))
            }
        } catch {
            if !restore(changes) { throw Problem.incomplete }
            throw error
        }
        undo = changes
    }

    func undoPlacement() throws {
        let changes = undo
        undo = []
        if !restore(changes) { throw Problem.incomplete }
    }

    private func restore(_ changes: [Change]) -> Bool {
        var complete = true
        for change in changes.reversed() {
            let handle = canonical(change.handle)
            guard allowed(handle),
                  (try? handle.frame()) == change.after,
                  NSScreen.screens.contains(where: { $0.visibleFrame.intersects(change.before) })
            else { complete = false; continue }
            do { try handle.place(change.before) } catch { complete = false }
        }
        return complete
    }
}
