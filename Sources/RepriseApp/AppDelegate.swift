import AppKit
import RepriseCore
import RepriseMac

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let dial = DialController()
    private let keys = HotKeys()
    private var item: NSStatusItem!
    private(set) var desktop: Desktop!
    private(set) var failures: [UInt32] = []
    private(set) var shortcutSettings: ShortcutSettings = .defaults
    private(set) var shortcutLoadFailed = false
    private var shortcutBindings: [HotKeys.Binding] = HotKeys.bindings
    let notice = StatusNotice()
    let palette = ProjectPalette()
    let zonePicker = ZonePickerController()
    let contextSuggestions = ContextSuggestionService()
    let automaticLinks = AutomaticLinkService()
    let minimizedLinks = MinimizedLinkService()
    /// The latest ordinary app in front, for when Reprise's own dialog covers it.
    var lastFrontApp: NSRunningApplication?
    let assistant = AssistantControl()
    /// The app that the user chose in the dial while it was closed.
    var awaitedApp: AwaitedApp?
    /// Windows to put away once the start has settled.
    var leftovers: Leftovers<ManagedWindow>?
    var notedLinks: NotedLinks<ManagedWindow>?
    var leftoverRetry: Task<Void, Never>?
    /// The app of each window that the start has put away and not yet told the user about.
    var putAwayAtStart: [String] = []
    var menuGeneration: UInt64 = 0
    var menuOpen = false
    private var wasTrusted = false
    let access = AccessRequest()
    private let accessLoss = AccessLossWatch()
    /// A visit started by a reviewed or AI switch keeps exactly what was approved.
    private(set) var restoreBlockedVisit: UUID?
    private lazy var restoreSchedule = RestoreSchedule(away: { ManagedWindow.screenLocked }, state: { [weak self] in
        self?.restoreState ?? .drop
    }, action: { [weak self] in self?.restoreLinksIfNeeded() })
    /// Writes the record of linked windows once the links have been still for a moment.
    private(set) lazy var recordSchedule = RestoreSchedule(state: { [weak self] in
        self?.recordState ?? .drop
    }, action: { [weak self] in self?.writeLinkRecord() })
    /// What the record on disk holds, if this run wrote it.
    var recorded: [NotedLink]?
    /// The links as they were when the record was last written.
    var recordedState: [Desktop.LinkState]?
    /// Windows that have come into view since then may now be told apart.
    var recordLooks = false
    /// A write has been asked for and not yet made.
    var recordPending = false
    /// The saved links have all been looked at once since Reprise started.
    var sawSavedLinks = false
    /// Windows whose links at this start come from the record alone. The note from an orderly quit a moment ago
    /// did not name them, so the record may be older than the user's last choice.
    var recordOnly: Set<HiddenWindow> = []
    /// Puts windows back in their zones once the screens have settled.
    private lazy var zoneSchedule = RestoreSchedule(away: { ManagedWindow.screenLocked }, state: { [weak self] in
        self?.zoneState ?? .drop
    }, action: { [weak self] in self?.placeZonesAgain() })
    private var zoneAttempts = 0
    let resourceOpening = ResourceOpening()
    var opening: Bool { resourceOpening.id != nil }
    /// Raised when the screens change and when the user changes Space. Guards whatever was read from the screen for
    /// one command: a frame, a zone, a display or a review.
    private(set) var displayGeneration: UInt64 = 0
    /// Raised only when the screens themselves change. Work that does not depend on the Space in view, such as
    /// linking windows after a start, goes on across a change of Space.
    private(set) var screenGeneration: UInt64 = 0
    var modal = false
    /// Set while the settings panel is open, which then shows messages itself.
    private var settingsReport: ((String, StatusNotice.Kind) -> Void)?
    var reviewingDialogs = false
    /// The folder that holds everything Reprise saves.
    let directory: URL
    /// What quitting asks of the desktop, the user and AppKit. Tests replace these and never show a dialog.
    var quitSeams = QuitSeams()
    /// Logout, restart, shutdown or a signal has asked Reprise to quit. Nobody waits for an answer then.
    var quitSignalled = false
    /// When macOS last said that the session is ending.
    private var poweringOffSince: ContinuousClock.Instant?
    /// The question about windows that could not be shown is open.
    private var askingToQuit = false
    private var signalSources: [DispatchSourceSignal] = []
    /// What starting asks of the user and of other apps. Tests replace these.
    var startSeams = StartSeams()
    /// A question was put at start, so the dial does not open on top of the answer.
    private(set) var askedAtStart = false
    /// Started at login or with `--quiet`. Nobody has asked to see Reprise then, so nothing opens by itself.
    private(set) var quietStart = false
    /// Told once the menu bar item exists.
    private(set) var startNotice: String?
    /// The menu bar item while the start is not complete. It becomes `item` when the start is, so that `item`
    /// keeps meaning that Reprise works.
    private var startItem: NSStatusItem?
    private var startMenu: StartMenu?
    /// The question that the start waits for, and what brings it in front of other windows.
    private var startQuestion: StartQuestion?
    private var questionForward: (() -> Void)?
    /// A question was put at start and has no answer yet. Reprise reads, hides and writes nothing until it has.
    var questionWaits: Bool { questionForward != nil }
    /// A copy that started first, seen at a later look than the one before the delegate was made. This start
    /// gives way to it.
    private(set) var startedFirst: pid_t?
    private(set) lazy var drag = ShiftDrag(modifier: { [weak self] in
        self?.desktop?.active.options.dragModifier ?? .disabled
    }, layout: { [weak self] screen in
        self?.desktop.active.template(for: screen.repriseKey) ?? .preset(.focus)
    }, allowed: { [weak self] window in
        guard let self, !self.modal, !self.dial.visible, !self.palette.visible, !self.zonePicker.active else { return false }
        return self.desktop.allowed(window)
    }, drop: { [weak self] window, placement in
        guard let self, !self.modal, !self.dial.visible, !self.palette.visible, !self.zonePicker.active else { return }
        self.quietFocus()
        do { if let note = try self.desktop.place(window, in: placement) { self.inform(note) } }
        catch Desktop.Problem.unsupported {
            self.inform("Appen bekräftade inte zonens storlek. Prova en bredare zon.", .warning)
        } catch { self.perform { throw error } }
        self.quietFocus()
    }, adjusted: { [weak self] window in
        // Where the user left it counts, whatever Reprise shows at the moment.
        self?.desktop?.noteHandMove(window)
        guard let self, !self.modal, !self.opening, !self.dial.visible, !self.palette.visible, !self.zonePicker.active else { return }
        do { try self.desktop.recordAdjustment(window) }
        catch { self.inform("Kunde inte spara den manuella justeringen", .failure) }
    })

    static var dataFolder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Reprise", isDirectory: true)
    }

    init(directory: URL) {
        self.directory = directory
        super.init()
    }

    /// Only the application itself is created this way.
    override convenience init() {
        self.init(directory: Self.dataFolder)
        startSeams.verdict = SingleInstance.verdict
    }

    #if DEBUG
    /// Exercise menu commands against an isolated catalogue without launching the application.
    /// Without a folder of its own the delegate gets one that does not exist, never the user's.
    convenience init(testing desktop: Desktop, directory: URL? = nil) {
        self.init(directory: directory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("Reprise-test-" + UUID().uuidString, isDirectory: true))
        self.desktop = desktop
    }
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The event that opened the app says whether macOS did it at login. It is at hand only now.
        quietStart = StartKind.quiet(arguments: CommandLine.arguments,
                                     event: NSAppleEventManager.shared().currentAppleEvent)
        followQuitRequests()
        // Asked also at a quiet start, and before this run reads or hides anything. The start goes on when the
        // question has its answer, which can be much later.
        settleLastRun { [weak self] working in self?.startWorking(besides: working) }
    }

    /// Everything a start does once nothing from the last run stands in its way.
    private func startWorking(besides working: pid_t?) {
        if let working { SingleInstance.giveWay(to: working, quiet: quietStart) }
        // Before the list is opened: a list that cannot be opened is asked about in a dialog, and Reprise must
        // be there to find meanwhile.
        placeStartItem()
        // Read before the note is taken, which deletes it.
        let noteWritten = QuitNote(directory: directory).written()
        // Asked before the session creates the list, which is what makes the folder look used.
        let newUser = FirstRun.isNew(directory: directory)
        guard let note = beginSession() else {
            if let startedFirst { SingleInstance.giveWay(to: startedFirst, quiet: quietStart) }
            NSApp.terminate(nil)
            return
        }
        // From here on this run may hide windows.
        SessionMarker(directory: directory).write(.running, started: ProcessFacts.started(getpid()) ?? 0)
        // Without window control nothing is linked at this start, so nothing is put away by it either.
        startLeftovers(note.windows, open: ManagedWindow.trusted)
        automaticLinks.count(missed: note.missed)
        let links = LinkRecord.merged(note: note.links,
                                      record: LinkRecord(directory: directory).read(note: noteWritten)) { $0.processLives }
        if !links.isEmpty { notedLinks = NotedLinks(links) }
        recordOnly = Set(links.map(\.window)).subtracting(note.links.map(\.window))
        desktop.recordChanged = { [weak self] in self?.requestRecord() }
        // A saved link is confirmed only after a signature check, when the command itself has returned.
        desktop.linkNotice = { [weak self] in self?.inform($0, $1) }
        LinkedCopies.isolated = { [weak self] in
            guard let desktop = self?.desktop else { return [] }
            return desktop.browser.dedicatedProcesses(projects: desktop.book.projects.map(\.id))
        }
        startAutomaticLinks()
        startMinimizedLinks()
        startAssistantControl()
        editMenu()
        // The same item as during the start, now with the menu of a Reprise that works.
        item = placeStartItem()
        startItem = nil
        startMenu = nil
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        loadShortcuts()
        updateLabel()
        checkPermission()
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke(_:)), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appLaunched(_:)),
            name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        // A new user reads why before macOS asks, so the guide opens in place of the request and the dial.
        let guided = !quietStart
            && FirstRun.opens(new: newUser, askedAtStart: askedAtStart, arguments: CommandLine.arguments)
        // The dial would cover or take focus from the system's own dialog.
        let asked = !guided && access.requestAtLaunch()
        if let startNotice { inform(startNotice) }
        if guided {
            showFirstRun(atStart: true)
        } else if StartRules.opensDial(askedForAccess: asked, askedAtStart: askedAtStart, quiet: quietStart) {
            showDial(held: false, limit: DialController.launchLimit)
        }
    }

    /// Opens the list and only then takes what the last run noted. A start that fails must leave the note, which
    /// is the only record of the windows that the last run hid. Nothing is returned when the start must end:
    /// the user chose to quit, or another copy started first (`startedFirst`).
    func beginSession() -> (windows: [HiddenWindow], links: [NotedLink], missed: [NoteGap: Int])? {
        guard openCatalogue() else { return nil }
        // The last point where this start has taken nothing that only one copy may have. The note is deleted
        // when it is taken, so a copy that gave way after that would leave the other one without it. The marker
        // is written right after.
        guard !mustGiveWay() else { return nil }
        return QuitNote(directory: directory).takeAll()
    }

    /// Asks once more whether another copy started first. The look before the delegate was made misses a copy
    /// that the kernel still lists under the program that started it, so two starts within the same moment can
    /// both pass it. By now that copy has been loaded for a long time. The copy that started first never gets
    /// this answer, so at least one of them keeps running.
    private func mustGiveWay() -> Bool {
        if startedFirst != nil { return true }
        guard case .yield(let first) = startSeams.verdict() else { return false }
        startedFirst = first
        return true
    }

    /// When the list cannot be opened the user is told why, and may look at the folder, try again, start over
    /// with a new list or quit. Returns false when the start must end.
    private func openCatalogue() -> Bool {
        while true {
            do {
                desktop = try startSeams.open?(directory) ?? Desktop(directory: directory)
                return true
            } catch {
                // A copy that started in the same moment may be the one that holds the list. Then there is
                // nothing wrong to ask the user about.
                guard !mustGiveWay() else { return false }
                askedAtStart = true
                guard tryAgain(after: ProjectStore(directory: directory).startProblem()) else { return false }
            }
        }
    }

    /// Returns true when the start is to be tried again: the user asked for it, or the old list has been moved
    /// aside or was found to be in order after all.
    private func tryAgain(after problem: ProjectStore.StartProblem) -> Bool {
        let message = StartFailure.message(problem), choices = StartFailure.choices(problem)
        while true {
            let answer = startSeams.askStart.map { $0(problem, message, choices.map(\.label)) }
                ?? choose(StartFailure.title, message: message, buttons: choices.map(\.label), escape: choices.count - 1)
                    .map { choices[$0].choice }
            switch answer {
            case .show:
                showFolder()
            case .retry:
                return true
            case .startOver:
                // Asked once more, and never offered where it cannot help.
                guard ProjectStore.canStartOver(problem), confirmStartOver() else { continue }
                do {
                    let folder = try ProjectStore(directory: directory).setAside(also: [DurableStore.folder])
                    startNotice = StartFailure.moved(to: folder)
                    return true
                } catch is ProjectStore.InOrder {
                    // What stopped the start went away while the question was open. The list is where it was.
                    tell(StartFailure.keptTitle, StartFailure.keptMessage)
                    return true
                } catch {
                    tell(StartFailure.notMovedTitle, StartFailure.notMovedMessage)
                }
            case .quit, nil:
                return false
            }
        }
    }

    private func tell(_ title: String, _ message: String) {
        if let tell = startSeams.tell { tell(title, message) } else { _ = prompt(title, message: message, button: "OK") }
    }

    private func confirmStartOver() -> Bool {
        if let confirm = startSeams.confirmStartOver { return confirm() }
        return prompt(StartFailure.confirmTitle, message: StartFailure.confirmMessage,
                      button: StartFailure.confirmButton, cancel: true, destructive: true) != nil
    }

    private func showFolder() {
        if let show = startSeams.showFolder { return show(directory) }
        var folder: ObjCBool = false
        if FileManager.default.fileExists(atPath: directory.path, isDirectory: &folder), folder.boolValue {
            NSWorkspace.shared.open(directory)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([directory.deletingLastPathComponent()])
        }
    }

    /// The menu bar item of a start that is not complete: the mark, and a menu that leads to the question that
    /// waits and out of Reprise. Made once.
    @discardableResult
    private func placeStartItem() -> NSStatusItem {
        if let startItem { return startItem }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = MenuBarMark.make()
        item.autosaveName = "Reprise"
        item.button?.imagePosition = .imageOnly
        item.button?.setAccessibilityLabel("Reprise")
        let menu = StartMenu(show: { [weak self] in self?.showWhatWaits() }, quit: { NSApp.terminate(nil) })
        item.menu = menu.menu
        startItem = item
        startMenu = menu
        return item
    }

    /// Looks at what the last run left. When it did not end in order, offers to bring every window back and
    /// waits for the answer without holding up the app: the menu bar item is there, and opening Reprise once
    /// more leads to the question. `proceed` is called once, when the start can go on, with the copy that is
    /// still at work if the marker belongs to one. Until then only the marker has been read, and nothing is
    /// hidden or written.
    func settleLastRun(then proceed: @escaping (pid_t?) -> Void) {
        let marker = SessionMarker(directory: directory)
        switch marker.last() {
        case .nothing: proceed(nil)
        case .working(let pid): proceed(pid)
        case .earlier:
            // Left by a logout, a restart or a shutdown. Every app has been started anew since then, so there
            // is nothing to ask about, and showing every window would only undo what macOS restored.
            marker.remove()
            proceed(nil)
        case .ended(let state):
            // Two starts within the same moment would otherwise both ask.
            guard !mustGiveWay() else { return proceed(startedFirst) }
            askedAtStart = true
            let control = startSeams.windowControl?() ?? ManagedWindow.trusted
            var answered = false
            let forward = (startSeams.askLastRun ?? putLastRunQuestion)(
                LastRun.title(state), LastRun.message(windowControl: control)) { [weak self] choice in
                guard let self, !answered else { return }
                answered = true
                self.questionForward = nil
                // The answer can come long after the question. A copy that works by now has hidden windows of
                // its own and written its own marker, and neither is this start's to touch.
                if case .working(let pid) = marker.last() { return proceed(pid) }
                self.startNotice = LastRun.settle(choice, windowControl: control, reveal: {
                    self.startSeams.reveal?() ?? LastRun.Reveal.live.run(limit: LastRun.Reveal.limit, windowControl: control)
                }, forget: { marker.remove() })
                proceed(nil)
            }
            if !answered { questionForward = forward }
        }
    }

    /// The question about the last run as a window of its own, with the menu bar item in place first.
    private func putLastRunQuestion(_ title: String, _ message: String,
                                    _ answer: @escaping (LastRun.Choice?) -> Void) -> () -> Void {
        placeStartItem()
        startItem?.button?.toolTip = StartMenu.waiting
        startItem?.button?.setAccessibilityHelp(StartMenu.waiting)
        let question = StartQuestion(title: title, message: message, buttons: LastRun.buttons, escape: 1) { [weak self] index in
            self?.startQuestion = nil
            self?.startItem?.button?.toolTip = nil
            self?.startItem?.button?.setAccessibilityHelp(nil)
            answer(index == 0 ? .reveal : .leave)
        }
        startQuestion = question
        question.show()
        return { [weak question] in question?.bringForward() }
    }

    /// Reprise was opened once more, or a second copy was started and gave way. Whatever waits for an answer
    /// comes forward. Otherwise the dial is shown. Nobody asked for that dial with a key, and macOS can send
    /// the same event by itself, so it closes when nobody uses it.
    func reopened() {
        switch StartRules.reopen(questionWaits: questionWaits, working: desktop != nil, dialogOpen: modal,
                                 dialOpen: dial.visible, paletteOpen: palette.visible) {
        case .question, .dialog: showWhatWaits()
        case .dial:
            // Someone who opens Reprise again while the guide is open is looking for the guide.
            if !FirstRunWindow.shared.bringForward() { showDial(held: false, limit: DialController.launchLimit) }
        case .nothing: break
        }
    }

    /// Brings the question of the start, or the dialog that is open, in front of other windows.
    private func showWhatWaits() {
        if let questionForward { return questionForward() }
        guard let dialog = NSApp.modalWindow else { return }
        NSApp.activate()
        dialog.makeKeyAndOrderFront(nil)
    }

    /// AppKit asks this from its own handler of the event, and not while a dialog runs as a modal session. In
    /// the running app the event therefore goes to a handler of Reprise's own (`followQuitRequests`), which
    /// answers the same way. This stays for a start where that handler is not in place.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        reopened()
        return true
    }

    func checkPermission() {
        let trusted = ManagedWindow.trusted
        Self.syncDragMonitor(
            trusted: trusted,
            monitoring: drag.monitoring,
            start: drag.start,
            stop: drag.stop
        )
        switch AccessChange.of(trusted: trusted, wasTrusted: wasTrusted) {
        case .granted:
            // Also covers startup, where this is the first check.
            requestRestore()
            followFrontmost()
            followLinkedApps()
        case .lost:
            // Their observers may never report again, also after a new grant, and an app that is still watched
            // is not asked again. Both therefore start empty at the grant.
            automaticLinks.watch?.stop()
            minimizedLinks.watch?.stop()
            // Nothing can be put away without access, and a window that is linked later is no longer part of the start.
            leftovers?.end(.busy)
            leftovers = nil
            if item != nil { inform(Desktop.Problem.noPermission.rawValue, .warning) }
        case nil:
            break
        }
        wasTrusted = trusted
        guard item != nil else { return }
        if trusted {
            access.stopWaiting()
            accessLoss.waitForLoss { [weak self] in self?.checkPermission() }
        } else {
            accessLoss.stopWaiting()
            access.waitForGrant { [weak self] in
                self?.checkPermission()
                self?.inform("Fönsterstyrning är aktiv.", .done)
            }
        }
    }

    /// Does nothing until launch has finished setting up the menu bar item.
    func requestRestore(after delay: Duration = .milliseconds(300)) {
        guard item != nil else { return }
        contextSuggestions.quiet(for: delay + ContextSuggestionGate.quiet)
        restoreSchedule.request(after: delay)
    }

    /// What waits for the user looks again, without asking for anything new. Once more a moment later, since the
    /// system can still read as locked when it says that the lock has ended.
    func userMayBeBack() {
        wakeSchedules()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.wakeSchedules()
        }
    }

    private func wakeSchedules() {
        restoreSchedule.wake()
        zoneSchedule.wake()
    }

    /// The links or the focus order have changed. With `looking`, windows that have just come into view are also
    /// looked at, to learn their numbers. Does nothing until launch has set up the menu bar item.
    func requestRecord(looking: Bool = false) {
        guard item != nil else { return }
        if looking { recordLooks = true }
        // A new request moves the time forward. Focus changes all the time, so only a look may do that.
        guard looking || !recordPending else { return }
        recordPending = true
        recordSchedule.request(after: Self.recordDelay)
    }

    var restoreState: RestoreSchedule.State {
        guard let desktop, ManagedWindow.trusted, restoreBlockedVisit != desktop.visit else { return .drop }
        let busy = opening || coversDesktop || NSEvent.pressedMouseButtons & 1 != 0
        return busy ? .wait : .ready
    }

    /// Stops a pass already in progress and blocks new ones for this visit. The visit keeps its ID when
    /// the approved workspace was already active, so the ID alone would not stop that pass.
    func blockRestore(service: RestoreService = .shared) {
        restoreBlockedVisit = desktop.visit
        service.cancel()
        leftoverRetry?.cancel()
        leftovers?.end(.busy)
        leftovers = nil
        notedLinks = nil
    }

    /// Never skipped while Reprise is busy, since the launch is announced only once. The schedule
    /// waits for an ongoing opening and drops the request if the visit is blocked.
    @objc private func appLaunched(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              Self.launchNeedsRestore(policy: app.activationPolicy, isCurrent: app == .current) else { return }
        // Give the app a moment to show its first window.
        requestRestore(after: .milliseconds(1500))
    }

    /// Focus changes that Reprise causes must lead neither to a suggestion nor to a link.
    func quietFocus() {
        contextSuggestions.quiet()
        automaticLinks.pause()
        minimizedLinks.pause()
    }

    /// May link the window that comes forward. Never switches workspace.
    @objc private func appActivated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        else { return }
        if app != .current { leftoverCameForward { $0.activated(app.processIdentifier, input: .current()) } }
        contextAppActivated(app)
        automaticAppActivated(app)
    }

    static func launchNeedsRestore(policy: NSApplication.ActivationPolicy, isCurrent: Bool) -> Bool {
        !isCurrent && policy == .regular
    }

    /// Uses the actual monitor state so a failed start is retried on the next check.
    static func syncDragMonitor(trusted: Bool, monitoring: Bool, start: () -> Void, stop: () -> Void) {
        guard trusted != monitoring else { return }
        if trusted { start() } else { stop() }
    }

    /// A display has come, gone or changed. Windows can have been moved out of view or out of their zones.
    @objc func displaysChanged(_ notification: Notification) {
        screenGeneration &+= 1
        viewInterrupted()
        leaveView()
        requestZones()
    }

    /// macOS can have moved windows while the Mac or its screens slept.
    @objc private func woke(_ notification: Notification) { requestZones() }

    /// Long enough for macOS to finish moving windows, and for windows that went out of view to be brought back
    /// first. See `viewInterrupted`. Another change meanwhile starts the wait over.
    static let screensSettle = Duration.seconds(4)
    /// A window that is still on its way back into view gets these further tries, two seconds apart.
    static let zoneRetries = 2

    func requestZones() {
        guard item != nil else { return }
        zoneAttempts = 0
        zoneSchedule.request(after: Self.screensSettle)
    }

    /// Waits while the screen is locked, while Reprise shows something of its own and while a button is down.
    var zoneState: RestoreSchedule.State {
        guard desktop != nil, ManagedWindow.trusted else { return .drop }
        return opening || coversDesktop || NSEvent.pressedMouseButtons & 1 != 0 ? .wait : .ready
    }

    private func placeZonesAgain() {
        guard !desktop.placeAgain(), zoneAttempts < Self.zoneRetries else { return }
        zoneAttempts += 1
        zoneSchedule.request(after: .seconds(2))
    }

    /// Another Space is the user's own choice. The screens are the same, so only what belongs to the view that the
    /// user has left is ended. A pass that links windows goes on.
    @objc func spaceChanged(_ notification: Notification) {
        minimizedLinks.pause()
        leaveView()
    }

    /// What the user sees is no longer what a command in progress was started for.
    private func leaveView() {
        displayGeneration &+= 1
        contextSuggestions.clear()
        if let id = resourceOpening.id { resourceOpening.cancel(id) }
        zonePicker.cancel()
        palette.cancel()
        notice.hide()
        dial.cancel()
        drag.cancel()
    }

    func currentScreen() -> NSScreen? {
        if let frame = try? desktop.front().frame(),
           let display = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }) {
            return display
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func shortcut(_ id: UInt32, down: Bool) {
        guard desktop != nil, !modal else { return }
        guard down else {
            if id == 1 { dial.release() }
            return
        }
        if zonePicker.active {
            zonePicker.cancel()
            if id == 14 || id == 15 { return }
        }
        checkPermission()
        if NSEvent.pressedMouseButtons & 1 != 0 {
            if let layout = Self.quickLayout(id) { _ = drag.latch(layout) }
            return
        }
        if id == 8 || id == 13 {
            recall()
            return
        }
        if id == 1 || id == 2 || id == 9 {
            if !dial.visible { showDial(held: id == 1) }
            // After a drag the dial stays open without the key. Pressing it again closes the dial.
            else if id != 1 || !dial.isHeld { dial.cancel() }
            return
        }
        guard !dial.visible, !palette.visible else { return }
        perform {
            if let layout = Self.quickLayout(id), let screen = currentScreen() {
                inform(try desktop.arrange(on: screen, template: layout))
                return
            }
            switch id {
            case 16:
                guard !opening else { inform("Vänta tills öppningen är klar.", .failure); return }
                try cycleWorkspaceWindows()
            case 15:
                try returnToPrevious()
            case 14:
                guard !opening else { inform("Vänta tills öppningen är klar.", .failure); return }
                let input = PlacementInput.capture()
                guard let target = desktop.zoneSelection(for: try desktop.front(), generation: displayGeneration)
                else { throw Desktop.Problem.noWindow }
                try showZonePicker(for: target, input: input)
            case 3:
                guard let target = desktop.zoneSelection(for: try desktop.front(), generation: displayGeneration)
                else { throw Desktop.Problem.noWindow }
                let zone = target.template.widths.count == 3 ? 1 : 0
                let note = try desktop.place(target, zone: zone, generation: displayGeneration)
                // A note says something about the link, good or bad. Which is not known here.
                inform("Placerat i zon \(zone + 1) · " + target.display.localizedName + (note.map { ". " + $0 } ?? ""),
                       note == nil ? .done : .neutral)
            case 6: try desktop.undoPlacement()
            case 7: try toggleLink(of: desktop.front())
            case 12:
                guard let handle = desktop.pinCandidate(for: try desktop.front())?.window else { throw Desktop.Problem.noGroup }
                inform(try desktop.togglePin(handle), .done)
            default: break
            }
        }
    }

    /// `limit` closes a dial that the user did not ask for and does not use.
    func showDial(held: Bool, review: Bool = false, limit: Duration? = nil) {
        guard !review || (!held && !opening) else { return }
        zonePicker.cancel()
        palette.cancel()
        drag.cancel()
        notice.hide()
        let display: NSScreen
        if held {
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) else { return }
            display = screen
            desktop.rememberFocus()
        } else {
            guard let screen = desktop.dialScreen() else { return }
            display = screen
        }
        // The dial lists links, not a live audit of every app. Both review and
        // switching refresh the catalogue of windows before acting.
        let items = desktop.dialItems(desktop.items(display: display.repriseKey, refresh: false))
        let active = desktop.active.id
        dial.isBusy = { [weak self] in
            guard let self else { return true }
            return self.opening || self.modal || self.palette.visible
        }
        if review {
            dial.show(items, active: active, held: false, screen: display, mode: .recallProject,
                      onSelect: reviewFromDial(on: display))
        } else {
            let alternative = held || opening ? nil : reviewFromDial(on: display)
            dial.show(items, active: active, held: held, screen: display,
                      links: ManagedWindow.trusted ? dialLinks(items, display: display.repriseKey) : nil,
                      limit: limit, onRecall: alternative,
                      onWindow: { [weak self] id, window in
                self?.perform { try self?.choose(window, in: id) }
            }, onSelect: { [weak self] id in
                self?.perform { try self?.switchTo(id) }
            })
        }
    }

    func returnToPrevious(expected: UUID? = nil) throws {
        guard let id = try desktop.returnTarget(expected: expected) else {
            inform("Byt arbetsyta en gång för att kunna gå tillbaka.", .failure)
            return
        }
        try switchTo(id, announce: true)
    }

    func switchTo(_ id: UUID, announce: Bool = false, resume: Bool = true,
                  restoring service: RestoreService = .shared) throws {
        quietFocus()
        let visit = desktop.visit
        defer {
            quietFocus()
            if desktop.visit != visit { noteStandingWindow() }
        }
        zonePicker.cancel()
        palette.cancel()
        drag.cancel()
        let timing = SwitchTiming()
        let input = PlacementInput.capture()
        timing.measure(.preparation) { desktop.rememberFocus() }
        let before = desktop.active.id
        // The first switch after a start must not take a window for unlinked before its links have been looked at.
        // Only in the running app, like the pass that follows the switch.
        let awaiting = resume && id != before && item != nil
            ? timing.measure(.preparation) { seeWindowsBeforeSwitch(to: id, service: service) } : []
        // A reviewed or AI switch changes only what was approved.
        let raised = try desktop.select(id, input: input, timing: timing, remembering: resume, awaiting: awaiting)
        if let pending = resourceOpening.id { resourceOpening.cancel(pending) }
        updateLabel()
        let changed = desktop.active.id != before
        if changed {
            // Windows of this workspace are in view now, and can be told apart for the record.
            requestRecord(looking: true)
            // What the start put away belonged to the workspace that was active then.
            putAwayAtStart = []
        }
        if changed, !raised, desktop.sharedPlacementFailed {
            inform("Arbetsytan byttes. Kontrollera fönsterfokus och zonerna.", .warning)
        }
        else if !raised { inform("Arbetsytan byttes. Kontrollera fönsterfokus.", .warning) }
        else if changed, desktop.sharedPlacementFailed {
            inform("Arbetsytan byttes. Ett fönster kunde inte placeras i sin zon.", .warning)
        }
        else if changed, desktop.skippedWindows > 0 {
            inform("Arbetsytan byttes. Ett fönster kunde inte döljas eller visas.", .warning)
        }
        else if announce { inform("Tillbaka till " + desktop.active.name, .done) }
        if resume, changed {
            showLinkedWindows()
            resumeAppsIfNeeded()
        }
        guard resume else {
            blockRestore(service: service)
            return
        }
        restoreBlockedVisit = nil
        // Skips apps that are being opened. Their windows are linked by that request.
        requestRestore()
    }

    var guide: ShortcutGuide {
        ShortcutGuide(failures: failures, bindings: shortcutBindings)
    }

    static func statusDescription(project: String, guide: ShortcutGuide) -> String {
        var parts = ["Reprise", project]
        if let dial = guide.dial { parts.append("Krans " + dial) }
        if let search = guide.search { parts.append("Sök " + search) }
        if !guide.unavailable.isEmpty { parts.append("Ej aktiva kortkommandon \(guide.unavailable.count)") }
        return parts.joined(separator: " · ")
    }

    func updateLabel() {
        notice.refreshLabel()
        var description = Self.statusDescription(project: desktop.active.name, guide: guide)
        if shortcutLoadFailed { description += " · Kortkommandona kunde inte läsas in" }
        item?.button?.toolTip = description
        item?.button?.setAccessibilityValue(desktop.active.name)
        item?.button?.setAccessibilityHelp(item?.button?.toolTip)
    }

    private nonisolated struct ShortcutsUnreadable: LocalizedError {
        var errorDescription: String? {
            "De sparade kortkommandona kunde inte läsas in. Läs in dem igen innan du sparar ändringar."
        }
    }

    private func registerShortcuts(_ bindings: [HotKeys.Binding]) -> [UInt32] {
        keys.install(bindings: bindings) { [weak self] id, down in
            self?.shortcut(id, down: down)
        }
    }

    /// A saved file that cannot be read is left untouched, and the default shortcuts are registered meanwhile.
    private func loadShortcuts() {
        do {
            let loaded = try ShortcutStore(directory: directory).load()
            let bindings = try loaded.bindings()
            shortcutSettings = loaded
            shortcutBindings = bindings
            shortcutLoadFailed = false
            failures = registerShortcuts(bindings)
        } catch {
            // The saved file cannot be read. It is left alone, and the defaults apply meanwhile.
            shortcutSettings = .defaults
            shortcutBindings = HotKeys.bindings
            shortcutLoadFailed = true
            failures = registerShortcuts(HotKeys.bindings)
        }
    }

    /// Registration changes can swallow a key release, so no held interaction may survive them.
    private func cancelHeldShortcuts() {
        zonePicker.cancel()
        palette.cancel()
        drag.cancel()
        dial.cancel()
    }

    func saveShortcuts(_ proposed: ShortcutSettings) throws {
        guard !shortcutLoadFailed else { throw ShortcutsUnreadable() }
        let bindings = try proposed.bindings()
        let current = shortcutSettings
        let store = ShortcutStore(directory: directory)
        cancelHeldShortcuts()
        defer { updateLabel() }
        try ShortcutSettings.apply(
            proposed,
            replacing: current,
            previousFailures: failures,
            register: { self.registerShortcuts($0) },
            persist: { try store.save(proposed, replacing: current) },
            report: { self.failures = $0 }
        )
        shortcutSettings = proposed
        shortcutBindings = bindings
    }

    /// An ordinary retry registers only missing shortcuts and leaves held interactions alone.
    func retryShortcuts() {
        guard !modal, !opening else { return }
        guard shortcutLoadFailed || !failures.isEmpty else { return }
        if shortcutLoadFailed {
            // A reload replaces the registrations that are live now.
            cancelHeldShortcuts()
            loadShortcuts()
        } else {
            failures = keys.retry { [weak self] id, down in
                self?.shortcut(id, down: down)
            }
        }
        updateLabel()
        if shortcutLoadFailed {
            inform("Kortkommandona kunde inte läsas in. De förvalda gäller så länge. Den sparade filen är orörd.", .failure)
        } else if failures.isEmpty {
            inform("Alla kortkommandon är registrerade. Prova dem, Reprise får inget besked om en annan app använder samma tangenter.", .done)
        } else {
            inform("Ej aktiva kortkommandon \(failures.count). Se Kortkommandon och hjälp.", .warning)
        }
    }

    func showSettings() {
        guard !modal, !opening else { return }
        // Read before the panel takes focus. This is the display the user was working on.
        let model = SettingsModel(owner: self, screen: currentScreen())
        settingsReport = { [weak model] in model?.report($0, $1) }
        _ = withDialog { () -> Void? in
            SettingsPanel.show(model)
            return ()
        }
        settingsReport = nil
        // Some commands need another workspace or panel, so they wait until the settings are gone.
        if let next = model.followup { perform { try next(self) } }
    }

    /// The settings panel holds `modal` for as long as it is open. A command from it may open its own dialog on top.
    /// This never returns to the event loop with `modal` released.
    func performFromSettings(_ action: (AppDelegate) throws -> Void) {
        let held = modal
        modal = false
        defer { modal = held }
        perform { try action(self) }
    }

    func inform(_ message: String) { inform(message, .neutral) }

    /// The kind gives the notice its symbol, beneath the menu bar and at the foot of the settings window. The open
    /// dial shows the words alone.
    func inform(_ message: String, _ kind: StatusNotice.Kind) {
        if let settingsReport { return settingsReport(message, kind) }
        // The dial covers the menu bar's notice, and shows what is linked now.
        guard !dial.showsLinks else { return dial.report(message) }
        if let button = item?.button { notice.show(message, kind: kind, from: button) }
    }

    func inform(_ message: String, _ kind: StatusNotice.Kind = .neutral, near window: ManagedWindow) {
        inform(message, kind, at: try? window.frame())
    }

    func inform(_ message: String, _ kind: StatusNotice.Kind = .neutral, at frame: CGRect?) {
        if let settingsReport { return settingsReport(message, kind) }
        guard !dial.showsLinks else { return dial.report(message) }
        if let button = item?.button { notice.show(message, kind: kind, from: button, near: frame) }
    }

    /// Links the window, or unlinks it if this is the second press in a row.
    func toggleLink(of window: ManagedWindow) throws {
        // Unlinking puts the window away, so its place is read first.
        let frame = try? window.frame()
        inform(try desktop.toggleBinding(window, confirmed: { linked, workspace in
            automaticLinks.unlinking.confirm(linked, in: workspace, same: { $0.same(as: $1) })
        }), at: frame)
        // A window that has been put away counts as chosen when it comes back.
        automaticLinks.putAway()
    }

    func perform(_ action: () throws -> Void) {
        // Menu and shortcut commands can move focus, and the activation arrives afterwards.
        quietFocus()
        defer { quietFocus() }
        do { try action() }
        catch {
            updateLabel()
            // A notice for a refusal, a dialog for what must not vanish unread.
            show(FailureReport.of(error))
        }
    }

    /// AppKit's own handler refuses a quit event while a dialog is open, without asking the delegate. Logout,
    /// restart and a quit from another program then fail. This handler asks the delegate every time.
    /// The same holds for the event that opening Reprise once more sends: measured on macOS 27.4, AppKit's
    /// handler does not ask the delegate during a modal session, and a handler of the app's own is reached.
    /// A dialog at start could then not be found again that way.
    private func followQuitRequests() {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(quitEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEQuitApplication))
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(reopenEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEReopenApplication))
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(poweringOff(_:)),
            name: NSWorkspace.willPowerOffNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(secondStart(_:)),
            name: SingleInstance.handover, object: nil, suspensionBehavior: .deliverImmediately)
        for number in [SIGTERM, SIGINT, SIGHUP] {
            // The default action ends the process at once, with windows still hidden.
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInitiated))
            source.setEventHandler { [weak self] in
                // The main dispatch queue is not served while a dialog that a menu command opened is up.
                // The main run loop is, in every mode a dialog or a menu uses.
                CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
                    MainActor.assumeIsolated { _ = self?.requestQuit(unattended: true) }
                }
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }
            source.resume()
            signalSources.append(source)
        }
    }

    /// Another copy was started and gave way. Answer as when Reprise is opened a second time.
    @objc private func secondStart(_ notification: Notification) { reopened() }

    @objc private func reopenEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        reopened()
    }

    @objc private func poweringOff(_ notification: Notification) { poweringOffSince = .now }

    @objc private func quitEvent(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        let reason = event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue
        guard requestQuit(unattended: QuitRules.system(reason: reason)) else { return }
        // Still running. The sender, such as the logout window, is told that the quit was declined.
        reply.setParam(NSAppleEventDescriptor(int32: Int32(userCanceledErr)), forKeyword: AEKeyword(keyErrorNumber))
    }

    /// Every request to quit from outside ends here: the system, another program or a signal.
    /// Returns true when Reprise keeps running.
    @discardableResult
    func requestQuit(unattended: Bool) -> Bool {
        if unattended { quitSignalled = true }
        guard !askingToQuit else {
            // The question about the remaining windows is open. Only a request that nobody can answer ends it.
            // The quit that asked then finishes on its own.
            guard unattended else { return true }
            (quitSeams.abort ?? { NSApp.abortModal() })()
            return false
        }
        (quitSeams.terminate ?? { NSApp.terminate(nil) })()
        // Reached only when the user chose to stay.
        return true
    }

    var quitUnattended: Bool {
        QuitRules.unattended(signalled: quitSignalled, sincePowerOff: poweringOffSince.map { $0.duration(to: .now) })
    }

    /// Shows the windows once and lets go. A dialog of Reprise's own that is open is abandoned as if it had been
    /// cancelled: Reprise quits from inside it, so nothing after it runs and nothing in it is approved.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let desktop else { return .terminateNow }
        let abandoned = modal
        // Only where a dialog is really on screen. The windows of other apps are about to come back.
        if abandoned, NSApp.modalWindow != nil { for window in NSApp.windows where window.isVisible { window.orderOut(nil) } }
        if let id = resourceOpening.id { resourceOpening.cancel(id) }
        minimizedLinks.pause()
        let note = QuitNote(directory: directory)
        // Read before the windows are let go: the numbers that are known already, also for a window that is not
        // found again when everything is shown.
        let known = desktop.recordedLinks(looking: false)
        let (remaining, revealed, linked, missed) = quitSeams.release?() ?? desktop.releaseForQuit()
        // A quit soon after a start hands on what that start had not finished.
        let windows = Array(Set(revealed + (leftovers?.windows ?? [])))
        let links = linked + (notedLinks?.links ?? []).filter { left in !linked.contains { $0.window == left.window } }
        var accepted = false
        if QuitRules.step(remaining: remaining, dialogOpen: abandoned, unattended: quitUnattended) == .ask {
            askingToQuit = true
            accepted = quitSeams.ask?() ?? (prompt("Alla fönster kunde inte visas",
                              message: "Vissa appar kan vara dolda eller ha fönster i Dock. Avbryt för att försöka igen innan kopplingarna avslutas.",
                              button: "Avsluta ändå", cancel: true, destructive: true) != nil)
            askingToQuit = false
            // Logout or a signal may have ended the question. Then nobody answers, and Reprise lets go.
            guard accepted || quitUnattended else { return .terminateCancel }
        }
        note.write(windows, links: links, missed: missed)
        // The note is good for five minutes. The record gives the same windows their links however late Reprise
        // starts again, for as long as their apps keep running.
        recordSchedule.cancel()
        // After the note, so that the record is never the older of the two.
        LinkRecord(directory: directory).write(LinkRecord.current(linked + known, waiting: notedLinks?.links ?? []))
        // The marker goes only when every window is back, or when the user chose to quit without them.
        let marker = SessionMarker(directory: directory)
        if QuitRules.unfinished(remaining: remaining, accepted: accepted) {
            marker.write(.unfinished, started: ProcessFacts.started(getpid()) ?? 0)
        } else {
            marker.remove()
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        access.stopWaiting()
        accessLoss.stopWaiting()
        restoreSchedule.cancel()
        zoneSchedule.cancel()
        recordSchedule.cancel()
        leftoverRetry?.cancel()
        contextSuggestions.clear()
        automaticLinks.stop()
        minimizedLinks.stop()
        assistant.stop()
        zonePicker.cancel()
        palette.cancel()
        notice.hide()
        drag.stop()
        keys.uninstall()
        dial.cancel()
        _ = desktop?.release()
    }

    func explainAccess() {
        guard prompt("Styr dina fönster",
                     message: "Du kan använda Krans utan fönsterstyrning. Slå på Reprise på sidan som öppnas. Den heter Förbigå skydd för system och appar i nyare versioner av macOS och Hjälpmedel i äldre. Behörigheten är bred och kan ge åtkomst till alla dina data, så godkänn bara en version du litar på. Reprise märker själv när du är klar. Full skivtillgång behövs inte.",
                     button: "Öppna inställningar", cancel: true) != nil else { return }
        PrivacySettings.control.open()
    }

    func help() {
        let modifier = desktop.active.options.dragModifier
        let gesture = modifier == .disabled ? "Zoner vid dragning är av." : modifier.guidance
        let hint = failures.isEmpty ? "Välj en arbetsyta i Krans eller sök efter den."
            : "Alla kortkommandon är inte aktiva. Försök aktivera dem igen i menyraden."
        _ = prompt("Kortkommandon och hjälp", message: hint, button: "OK",
                   document: guide.help(gesture: gesture))
    }
}

/// The parts of quitting that reach outside the delegate.
@MainActor
struct QuitSeams {
    var release: (() -> (remaining: Int, revealed: [HiddenWindow], links: [NotedLink], missed: [NoteGap]))?
    /// Whether the user chose to quit with windows still hidden.
    var ask: (() -> Bool)?
    var terminate: (() -> Void)?
    /// Ends the open question without an answer.
    var abort: (() -> Void)?
}

/// What a request to quit leads to once the windows have been shown.
enum QuitRules {
    enum Step: Equatable { case ask, leave }

    /// How long a notice that the session is ending counts. A logout that someone cancelled must not silence
    /// the question for good.
    static let poweringOff: Duration = .seconds(300)

    /// A question is put only to someone who can answer it. At logout, restart, shutdown and after a signal
    /// nobody waits for an answer, and a dialog that was open when the request came is abandoned as it is.
    static func step(remaining: Int, dialogOpen: Bool, unattended: Bool) -> Step {
        remaining > 0 && !dialogOpen && !unattended ? .ask : .leave
    }

    /// The reasons macOS gives in the quit event when it ends the session, whether it has asked the user or not.
    static func system(reason: OSType?) -> Bool {
        guard let reason else { return false }
        return [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAERestart, kAEShowShutdownDialog, kAEShutDown]
            .contains { OSType($0) == reason }
    }

    static func unattended(signalled: Bool, sincePowerOff: Duration?) -> Bool {
        signalled || sincePowerOff.map { $0 >= .zero && $0 <= poweringOff } == true
    }

    /// Windows were left hidden without the user having said so. The next start then offers to show them.
    static func unfinished(remaining: Int, accepted: Bool) -> Bool { remaining > 0 && !accepted }
}

/// What a start shows by itself.
enum StartRules {
    /// The dial opens by itself only at a start that somebody is looking at. It would cover the system's request
    /// for window control and lie on top of an answer that was just given, and at login or with `--quiet`
    /// nobody has asked to see it. An open dial holds up saved links and assistants.
    static func opensDial(askedForAccess: Bool, askedAtStart: Bool, quiet: Bool) -> Bool {
        !askedForAccess && !askedAtStart && !quiet
    }

    enum Reopen: Equatable { case question, dialog, dial, nothing }

    /// What opening Reprise once more leads to. A question that the start waits for and a dialog that is open
    /// come forward, also before the list is open: that is how the user finds them again. The dial needs a
    /// Reprise that works, and is not shown on top of itself or of the search.
    static func reopen(questionWaits: Bool, working: Bool, dialogOpen: Bool, dialOpen: Bool, paletteOpen: Bool) -> Reopen {
        if questionWaits { return .question }
        if dialogOpen { return .dialog }
        return working && !dialOpen && !paletteOpen ? .dial : .nothing
    }
}

/// The parts of starting that reach the screen or other apps.
@MainActor
struct StartSeams {
    /// Puts the question about the last run. `answer` gets the choice, or nothing when no answer was given, and
    /// may be called much later. Returns what brings the question in front of other windows.
    var askLastRun: ((_ title: String, _ message: String, _ answer: @escaping (LastRun.Choice?) -> Void) -> () -> Void)?
    var reveal: (() -> LastRun.Outcome)?
    var windowControl: (() -> Bool)?
    var open: ((URL) throws -> Desktop)?
    /// The answer to why the list could not be opened, with the text and the buttons that would be shown.
    var askStart: ((_ problem: ProjectStore.StartProblem, _ message: String, _ buttons: [String]) -> StartFailure.Choice?)?
    var confirmStartOver: (() -> Bool)?
    var showFolder: ((URL) -> Void)?
    var tell: ((_ title: String, _ message: String) -> Void)?
    /// Whether another copy started first. Only the application itself asks the kernel. A delegate made any
    /// other way is alone, so a test never measures itself against the processes that happen to run.
    var verdict: () -> SingleInstance.Verdict = { .run }
}
