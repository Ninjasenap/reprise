import AppKit
import RepriseCore
import RepriseMac

/// Pure decisions about suggestions. Nothing here reads a window or a process.
enum ContextSuggestionRules {
    /// Process-local facts about an app's explicitly linked window.
    struct Live: Equatable {
        let workspaces: Set<UUID>
        let pinned: Bool
        let reserved: Bool
    }

    struct Match: Equatable {
        let link: DurableLink
        let workspace: UUID
        var key: RestoreRules.Key { .init(workspace: workspace, bundleID: link.app.bundleID) }
    }

    /// The app's saved link, if it names exactly one existing workspace and that is not the active one.
    /// An app that belongs to several workspaces gives no suggestion.
    static func rule(for bundleID: String, in rules: [DurableLink], active: UUID, known: Set<UUID>) -> Match? {
        guard let rule = rules.first(where: { $0.app.bundleID == bundleID }),
              case let targets = rule.workspaces.intersection(known), targets.count == 1,
              let target = targets.first, target != active else { return nil }
        return Match(link: rule, workspace: target)
    }

    /// An unlinked window relies on the saved link alone. A live link must agree with it.
    static func agrees(_ live: Live?, target: UUID, active: UUID) -> Bool {
        guard let live else { return true }
        return live.workspaces.contains(target) && !live.pinned && !live.reserved && !live.workspaces.contains(active)
    }
}

/// Limits when suggestions may appear. Lives in memory only and records no history of used apps.
struct ContextSuggestionGate {
    typealias Instant = ContinuousClock.Instant
    typealias Key = RestoreRules.Key

    /// How long an app must stay frontmost.
    static let settle = Duration.milliseconds(1200)
    /// Activations this soon after a Reprise action are treated as caused by it.
    static let quiet = Duration.seconds(2)
    /// Limits repeated signature checks when no suggestion results.
    static let retry = Duration.seconds(60)
    static let cooldown = Duration.seconds(600)

    private var quietUntil: Instant?
    private var ownActive = false
    private var held: [Key: Instant] = [:]
    private var dismissed: Set<Key> = []

    mutating func quiet(from now: Instant, for duration: Duration = Self.quiet) {
        quietUntil = max(quietUntil ?? now, now + duration)
    }

    /// The first activation after Reprise itself was active may be a dialog returning focus.
    mutating func accepts(own: Bool, now: Instant) -> Bool {
        let returning = ownActive
        ownActive = own
        guard !own, !returning else { return false }
        return quietUntil.map { now >= $0 } ?? true
    }

    func allows(_ key: Key, now: Instant) -> Bool {
        !dismissed.contains(key) && (held[key].map { now >= $0 } ?? true)
    }

    mutating func hold(_ key: Key, from now: Instant, for duration: Duration) {
        held[key] = max(held[key] ?? now, now + duration)
    }

    /// Lasts until Reprise restarts or suggestions are turned on again.
    mutating func dismiss(_ key: Key) { dismissed.insert(key) }
}

@MainActor
final class ContextSuggestionService {
    /// Must be unchanged from the notice to the click. Ordinary drags in the app, such as selecting
    /// text, are not included.
    struct Anchor: Equatable {
        let visit: UUID, revision: Int64, manual: UInt64, display: UInt64
    }

    struct Suggestion {
        let id = UUID()
        let rule: ContextSuggestionRules.Match
        let app: NSRunningApplication
        let anchor: Anchor
    }

    static let enabledKey = "contextSuggestionsEnabled"

    private let defaults: UserDefaults
    private var task: Task<Void, Never>?
    private(set) var current: Suggestion?
    var gate = ContextSuggestionGate()

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Off unless explicitly turned on.
    var enabled: Bool { defaults.object(forKey: Self.enabledKey) as? Bool == true }

    func setEnabled(_ value: Bool) {
        clear()
        gate = .init()
        defaults.set(value, forKey: Self.enabledKey)
    }

    /// Call around Reprise's own actions. A suggestion already shown is checked again when clicked.
    func quiet(for duration: Duration = ContextSuggestionGate.quiet) {
        cancelCheck()
        gate.quiet(from: .now, for: duration)
    }

    func cancelCheck() {
        task?.cancel()
        task = nil
    }

    func clear() {
        cancelCheck()
        current = nil
    }

    func start(_ work: @escaping @MainActor () async -> Void) {
        cancelCheck()
        task = Task { @MainActor in await work() }
    }

    func present(_ suggestion: Suggestion) {
        current = suggestion
        gate.hold(suggestion.rule.key, from: .now, for: ContextSuggestionGate.cooldown)
    }

    func dismiss(_ suggestion: Suggestion) {
        gate.dismiss(suggestion.rule.key)
        if current?.id == suggestion.id { current = nil }
    }
}

// MARK: - Observation

extension AppDelegate {
    /// Every activation replaces the previous check and its suggestion.
    func contextAppActivated(_ app: NSRunningApplication) {
        let service = contextSuggestions
        service.clear()
        // Automatic links would connect the same window here instead.
        guard desktop != nil, service.enabled, !desktop.linksAutomatically,
              service.gate.accepts(own: app == .current, now: .now),
              WorkspaceCycle.eligible(app), !ResumeService.shared.isBusy,
              let context = restoreContext() else { return }
        service.start { [weak self] in
            do { try await Task.sleep(for: ContextSuggestionGate.settle) } catch { return }
            await self?.checkContext(app, context: context, service: service)
        }
    }

    private func checkContext(_ app: NSRunningApplication, context: RestoreContext,
                              service: ContextSuggestionService) async {
        let steady: @MainActor () -> Bool = {
            !Task.isCancelled && service.enabled && self.contextIdle && self.restoreContext() == context
                && self.contextFrontmost(app)
        }
        guard steady(), let rule = contextRule(for: app), let url = app.bundleURL,
              service.gate.allows(rule.key, now: .now) else { return }
        service.gate.hold(rule.key, from: .now, for: ContextSuggestionGate.retry)
        let approved = rule.link.app
        let pid = app.processIdentifier
        do {
            // Blocking disk work, possibly for seconds. Everything is checked again afterwards.
            try await Task.detached(priority: .utility) {
                _ = try ResumeSignature.verify(approved, at: url)
                try ResumeSignature.verifyRunning(approved, pid: pid)
            }.value
        } catch { return }
        guard steady(), contextWindowAgrees(app, rule: rule), contextRule(for: app) == rule,
              (try? desktop.confirmCatalogue()) != nil,
              let anchor = contextAnchor(),
              let project = desktop.book.projects.first(where: { $0.id == rule.workspace }),
              // Last, because the window and store reads can block.
              steady() else { return }
        service.present(.init(rule: rule, app: app, anchor: anchor))
        inform("\(app.localizedName ?? "Appen") hör till \(project.name). Öppna Reprises meny om du vill byta.")
    }

    private var contextIdle: Bool {
        !reviewingDialogs && !menuOpen && !dial.visible && !palette.visible && !zonePicker.active
            && !ResumeService.shared.isBusy && NSEvent.pressedMouseButtons & 1 == 0
    }

    private func contextFrontmost(_ app: NSRunningApplication) -> Bool {
        WorkspaceCycle.eligible(app) && NSWorkspace.shared.frontmostApplication?.isEqual(app) == true
    }

    /// Nil while Reprise is busy or lacks access.
    private func contextAnchor() -> ContextSuggestionService.Anchor? {
        restoreContext().map {
            .init(visit: $0.visit, revision: $0.revision, manual: $0.manual, display: $0.display)
        }
    }

    /// The saved rule for the only running copy of the only installed copy in the Applications folder.
    private func contextRule(for app: NSRunningApplication) -> ContextSuggestionRules.Match? {
        guard let id = app.bundleIdentifier, ResumePolicy.allows(id),
              let url = app.bundleURL, ResumePolicy.isStandardLocation(url),
              let rules = try? RestoreService.shared.store.load(),
              let rule = ContextSuggestionRules.rule(for: id, in: rules, active: desktop.active.id,
                                                     known: Set(desktop.book.projects.map(\.id))),
              !desktop.wasRemoved(id, from: rule.workspace) else { return nil }
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        guard copies.count == 1, copies[0].isEqual(app) else { return nil }
        let installed = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id)
            .filter(ResumePolicy.isStandardLocation)
        return Set(installed.map(\.path)) == [url.path] ? rule : nil
    }

    /// Requires exactly one visible window. Reads no titles. Call only after the signature check.
    private func contextWindowAgrees(_ app: NSRunningApplication, rule: ContextSuggestionRules.Match) -> Bool {
        guard case .ready(let only) = ManagedWindow.soleWindow(in: app) else { return false }
        let linked = desktop.linkedWindow(in: app)
        if let linked, !linked.same(as: only) { return false }
        let live = desktop.sharing(for: linked).map {
            ContextSuggestionRules.Live(workspaces: $0.plan.workspaces, pinned: $0.pinned, reserved: $0.reserved)
        }
        return ContextSuggestionRules.agrees(live, target: rule.workspace, active: desktop.active.id)
    }
}

// MARK: - Menu

extension AppDelegate {
    static var contextSuggestionLimits: String {
        """
        När du byter till en app som du har sparat på en annan arbetsyta kan Reprise föreslå att du byter dit. \
        Reprise byter aldrig själv. Du väljer bytet i menyn.

        Förslaget visas bara om appens signatur stämmer, appen har exakt ett synligt fönster och kopplingen är entydig. \
        Fästa fönster och fönster som delas med den aktiva arbetsytan ger inget förslag.

        Samma förslag visas högst var tionde minut. Avfärdar du det visas det inte igen förrän Reprise har startats om \
        eller du har slagit av och på förslagen.

        Kontrollen sker på den här datorn. Reprise läser inte fönstertitlar, dokument eller tangenttryckningar för \
        förslagen. Byter du via ett förslag öppnas inga appar.
        """
    }

    // HOOK (StatusMenu.swift, menuNeedsUpdate), directly after `addRestoreMenu(to: menu, front: front)`:
    //     addContextSuggestions(to: menu)
    // It must stay after the early return for `opening`. No other hook is needed.
    func addContextSuggestions(to menu: NSMenu) {
        addContextSuggestions(to: menu, service: contextSuggestions)
    }

    /// Browsing the menu never verifies an app or switches workspace.
    func addContextSuggestions(to menu: NSMenu, service: ContextSuggestionService) {
        guard let desktop else { return }
        let ready = !opening && !modal
        let section = submenu("Förslag på arbetsyta", in: menu)
        if let suggestion = service.current, contextStillCurrent(suggestion, service: service),
           let project = desktop.book.projects.first(where: { $0.id == suggestion.rule.workspace }) {
            let row = add("Byt till \(project.name)", to: section) {
                try $0.acceptContextSuggestion(suggestion, service: service)
            }
            row.isEnabled = ready
            row.toolTip = "\(suggestion.app.localizedName ?? "Appen") är sparad på \(project.name). Inga appar öppnas."
            add("Avfärda förslaget", to: section) { _ in service.dismiss(suggestion) }.isEnabled = ready
            section.addItem(.separator())
        }
        let enabled = service.enabled
        let toggle = add("Föreslå arbetsyta när jag byter app", to: section) { owner in
            service.setEnabled(!enabled)
            owner.inform(enabled ? "Förslag på arbetsyta är av." : "Förslag på arbetsyta är på. Reprise byter aldrig själv.")
        }
        toggle.state = enabled ? .on : .off
        toggle.isEnabled = ready && !desktop.linksAutomatically
        if desktop.linksAutomatically {
            toggle.toolTip = "Används inte medan Koppla fönster automatiskt är på."
        }
        add("Så fungerar det…", to: section) { owner in
            _ = owner.prompt("Förslag på arbetsyta", message: Self.contextSuggestionLimits, button: "OK")
        }.isEnabled = ready
    }

    private func contextStillCurrent(_ suggestion: ContextSuggestionService.Suggestion,
                                     service: ContextSuggestionService) -> Bool {
        service.enabled && service.current?.id == suggestion.id && contextFrontmost(suggestion.app)
            && contextAnchor() == suggestion.anchor
    }

    /// The same process was verified before the notice. State that can change since then is read again.
    private func acceptContextSuggestion(_ suggestion: ContextSuggestionService.Suggestion,
                                         service: ContextSuggestionService) throws {
        guard contextStillCurrent(suggestion, service: service), contextIdle,
              contextRule(for: suggestion.app) == suggestion.rule,
              contextWindowAgrees(suggestion.app, rule: suggestion.rule),
              (try? desktop.confirmCatalogue()) != nil,
              contextStillCurrent(suggestion, service: service), contextIdle else {
            service.clear()
            inform("Förslaget gäller inte längre. Arbetsytan är oförändrad.")
            return
        }
        service.clear()
        // Never launches apps or restores links as a side effect of a suggestion.
        try switchTo(suggestion.rule.workspace, resume: false)
    }
}
