import AppKit
import Darwin
import RepriseMac

/// Which windows were hidden and which were linked when Reprise quit. Quitting shows them all, and a start soon
/// afterwards puts the same ones away again and gives the same ones their own links. Holds process numbers, start
/// times, window numbers, and workspaces and zones by identifier. Never a name or title. Read once, then gone.
struct QuitNote {
    static let name = "hidden-windows.json"
    /// Long enough for an update or a restart of Reprise.
    static let lifetime = 300.0
    private static let limit = 65_536

    private struct Content: Codable {
        let version: Int
        let written: Double
        let windows: [HiddenWindow]
        /// Absent in notes from earlier builds, which in turn ignore it.
        let links: [NotedLink]?
        /// How many linked windows were left out, by reason. Absent in notes from earlier builds.
        let missed: [String: Int]?
    }

    let directory: URL
    private var path: String { directory.appendingPathComponent(Self.name).path }

    /// Replaces any earlier note. Without windows and reasons there is none.
    func write(_ windows: [HiddenWindow], links: [NotedLink] = [], missed: [NoteGap] = [], now: Date = Date()) {
        let counts = Dictionary(missed.map { ($0.rawValue, 1) }, uniquingKeysWith: +)
        guard Self.remove(path), !(windows.isEmpty && links.isEmpty && missed.isEmpty),
              let data = try? JSONEncoder().encode(Content(version: 1, written: now.timeIntervalSinceReferenceDate,
                                                          windows: windows, links: links,
                                                          missed: counts.isEmpty ? nil : counts)) else { return }
        guard data.count <= Self.limit else {
            // Putting windows away matters more than an unusually large list of links.
            if !links.isEmpty { write(windows, missed: missed, now: now) }
            return
        }
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        let written = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        if written != data.count { _ = Self.remove(path) }
    }

    /// Always deletes the note. One that cannot be deleted, is too old or is damaged gives nothing.
    func take(now: Date = Date()) -> [HiddenWindow] { takeAll(now: now).windows }

    func takeAll(now: Date = Date()) -> (windows: [HiddenWindow], links: [NotedLink], missed: [NoteGap: Int]) {
        let data = read()
        guard Self.remove(path), let data, let content = try? JSONDecoder().decode(Content.self, from: data),
              content.version == 1 else { return ([], [], [:]) }
        let age = now.timeIntervalSinceReferenceDate - content.written
        guard (0...Self.lifetime).contains(age) else { return ([], [], [:]) }
        let missed = (content.missed ?? [:]).compactMap { name, count in NoteGap(rawValue: name).map { ($0, count) } }
        return (content.windows, content.links ?? [], Dictionary(uniqueKeysWithValues: missed))
    }

    /// When the note was written, however long ago. Only reads.
    func written() -> Double? {
        read().flatMap { try? JSONDecoder().decode(Content.self, from: $0) }?.written
    }

    private func read() -> Data? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o077 == 0, info.st_size > 0, info.st_size <= Self.limit else { return nil }
        var data = Data(count: Int(info.st_size))
        let count = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        return count == data.count ? data : nil
    }

    private static func remove(_ path: String) -> Bool { unlink(path) == 0 || errno == ENOENT }
}

/// What the tidying after a restart needs from the desktop.
@MainActor
struct LeftoverDesk<Window> {
    /// Why nothing can be put away now.
    let blocked: () -> LeftoverCode?
    /// Windows in view, each with the noted entries that can be it.
    let find: ([HiddenWindow]) -> [(window: Window, noted: [HiddenWindow])]
    /// Linked to the active workspace, or pinned.
    let belongs: (Window) -> Bool
    /// The window in use, or one of an app in front that does not say which window it is.
    let inFront: (Window) -> Bool
    let hide: ([Window]) -> Void
    let concealed: (Window) -> Bool
}

/// The windows to put away while Reprise starts: those from the note, and those that the start has linked only to
/// other workspaces. A window leaves it only when it is confirmed out of view, when the user has chosen its app, or
/// when the time runs out. Anything the user does meanwhile takes precedence.
@MainActor
final class Leftovers<Window> {
    /// Between the attempts that follow once the saved links have been restored.
    static var pauses: [Duration] { [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(15)] }

    private(set) var windows: [HiddenWindow]
    let visit: UUID
    private var until: ContinuousClock.Instant
    /// Since when Reprise's own dial, menu or dialog is open.
    private var coveredSince: ContinuousClock.Instant?
    private let presses: UInt32
    private let log: (LeftoverCode) -> Void
    private var gate = AutomaticLinkGate()
    /// The app in front, until Reprise has seen another one.
    private var last: pid_t?
    private var visited: Set<pid_t> = []
    /// Came forward just now. A press is counted a moment later.
    private var undecided: [pid_t: ContinuousClock.Instant] = [:]
    private var tried: [HiddenWindow: [Window]] = [:]
    private var reasons: [HiddenWindow: LeftoverCode] = [:]
    /// True while the start may still link windows that belong elsewhere. An empty list is kept until then.
    private(set) var open: Bool
    /// Windows that were in view when Reprise quit, or when it was not running. The user is told when they go.
    private var added: Set<HiddenWindow> = []
    /// Called with the added windows that are confirmed out of view.
    var putAway: (([Window]) -> Void)?

    init(_ windows: [HiddenWindow], visit: UUID, front: pid_t?, input: InputCount, now: ContinuousClock.Instant = .now,
         open: Bool = false, log: @escaping (LeftoverCode) -> Void = { _ in }) {
        self.windows = windows
        self.visit = visit
        self.open = open
        self.log = log
        last = front
        presses = input.presses
        until = now + .seconds(QuitNote.lifetime)
        gate.mark(input, now: now)
    }

    var pids: Set<pid_t> { Set(windows.map(\.pid)) }

    /// Windows that the start has just linked, none of them to the active workspace. The same rules apply to them
    /// as to the windows from the note. One that the note names already is not told about.
    func add(_ entries: [HiddenWindow]) {
        guard open else { return }
        for entry in entries where !windows.contains(entry) {
            windows.append(entry)
            added.insert(entry)
        }
    }

    /// The start has looked at every saved link once. Nothing more is added.
    func close() { open = false }

    /// Nothing is put away while Reprise's own dial, menu or dialog is open, so that time does not count.
    func cover(_ covered: Bool, now: ContinuousClock.Instant = .now) {
        if covered {
            if coveredSince == nil { coveredSince = now }
        } else if let since = coveredSince {
            until += since.duration(to: now)
            coveredSince = nil
        }
    }

    /// Tries after each pause. When Reprise's own dial, menu or dialog has been open, the pauses start over once it is
    /// closed. The first attempt then waits until the press that closed it has been counted.
    static func retry(pauses: [Duration] = pauses, covered: () -> Bool, attempt: () -> Bool,
                      sleep: (Duration) async throws -> Void) async throws {
        var remaining = pauses[...]
        while let pause = remaining.popFirst() {
            try await sleep(pause)
            if covered() {
                while covered() { try await sleep(.milliseconds(250)) }
                try await sleep(AutomaticLinkGate.settling)
                // Opened again meanwhile.
                if covered() { remaining = [.zero] + pauses; continue }
                remaining = pauses[...]
            }
            guard attempt() else { return }
        }
    }

    /// Returning to the app that was in front all along is no choice.
    func activated(_ pid: pid_t, input: InputCount, now: ContinuousClock.Instant = .now) {
        if pid != last { cameForward(pid, input: input, now: now) }
        last = pid
    }

    /// Another window came forward within the app.
    func focusChanged(in pid: pid_t, input: InputCount, now: ContinuousClock.Instant = .now) {
        cameForward(pid, input: input, now: now)
    }

    /// macOS also moves focus by itself when the earlier run quits and shows its windows. As for automatic links, only
    /// a press makes it a choice.
    private func cameForward(_ pid: pid_t, input: InputCount, now: ContinuousClock.Instant) {
        undecided[pid] = now
        settle(input, now: now)
    }

    /// Call again when a press must have been counted.
    func settle(_ input: InputCount, now: ContinuousClock.Instant = .now) {
        for (pid, event) in undecided {
            switch gate.verdict(event: event, launching: false, input: input, now: now) {
            case .wait: continue
            case .accept: visited.insert(pid)
            case .refuse: break
            }
            undecided[pid] = nil
        }
    }

    /// Puts away what can be put away now. Windows of the apps in `held` wait, since a link may place them in view here.
    func attempt(held: Set<pid_t> = [], visit: UUID, input: InputCount, now: ContinuousClock.Instant = .now,
                 desk: LeftoverDesk<Window>) {
        guard visit == self.visit else { return end(.workspaceChanged) }
        guard coveredSince == nil else { return note(windows, .busy) }
        guard now < until else { return end(.late) }
        settle(input, now: now)
        confirm(desk)
        leave(windows.filter { visited.contains($0.pid) }, .visited)
        let waiting = windows.filter { held.contains($0.pid) || undecided[$0.pid] != nil }
        note(waiting, .held)
        let ready = windows.filter { !waiting.contains($0) }
        guard !ready.isEmpty else { return }
        if let code = desk.blocked() { return note(ready, code) }
        let found = desk.find(ready)
        note(ready.filter { entry in !found.contains { $0.noted.contains(entry) } }, .notFound)
        var chosen: [(window: Window, noted: [HiddenWindow])] = []
        for item in found {
            if desk.belongs(item.window) { note(item.noted, .linkedHere) }
            else if desk.inFront(item.window) {
                // Whoever has typed or clicked since the start may be working in it.
                if input.presses != presses { leave(item.noted, .visited) } else { note(item.noted, .inFront) }
            } else { chosen.append(item) }
        }
        guard !chosen.isEmpty else { return }
        for entry in chosen.flatMap(\.noted) { tried[entry] = [] }
        for item in chosen { for entry in item.noted { tried[entry]?.append(item.window) } }
        desk.hide(chosen.map(\.window))
        gate.mark(input, now: now)
        confirm(desk)
        note(windows.filter { entry in chosen.contains { $0.noted.contains(entry) } }, .noEffect)
    }

    /// The last attempt is over.
    func end(_ code: LeftoverCode) {
        open = false
        leave(windows, code)
    }

    /// Some windows are on their way when the attempt ends, so this is also the first step of the next one. Windows
    /// that look alike are confirmed together.
    private func confirm(_ desk: LeftoverDesk<Window>) {
        let gone = windows.filter { entry in tried[entry].map { !$0.isEmpty && $0.allSatisfy(desk.concealed) } ?? false }
        let told = gone.filter(added.contains).flatMap { tried[$0] ?? [] }
        leave(gone, .putAway)
        if !told.isEmpty { putAway?(told) }
    }

    private func leave(_ entries: [HiddenWindow], _ code: LeftoverCode) {
        note(entries, code)
        windows.removeAll(where: entries.contains)
        for entry in entries {
            tried[entry] = nil
            added.remove(entry)
        }
    }

    /// Counts each reason once in a row for a window, not once for every attempt.
    private func note(_ entries: [HiddenWindow], _ code: LeftoverCode) {
        for entry in entries where reasons.updateValue(code, forKey: entry) != code { log(code) }
    }
}

extension AppDelegate {
    /// `open` also without a note, so that the start can put away windows that it links only to other workspaces.
    func startLeftovers(_ note: [HiddenWindow], open: Bool = false) {
        guard !note.isEmpty || open else { return }
        leftovers = Leftovers(note, visit: desktop.visit,
                              front: NSWorkspace.shared.frontmostApplication?.processIdentifier, input: .current(),
                              open: open, log: { [weak self] in self?.automaticLinks.count($0) })
        leftovers?.putAway = { [weak self] in self?.putAwayAtStart += $0.map(\.appName) }
        // The dial opens at launch and can stay open for a long time before the first attempt.
        Task { @MainActor [weak self, weak leftovers] in
            while let self, let leftovers, self.leftovers === leftovers {
                leftovers.cover(coversDesktop)
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// Reprise's own dial, menu or dialog is open, or the screen is locked.
    var coversDesktop: Bool {
        ManagedWindow.screenLocked || modal || reviewingDialogs || menuOpen || dial.visible || palette.visible || zonePicker.active
    }

    /// An app or window came forward. The press behind it may not have been counted yet.
    func leftoverCameForward(_ report: (Leftovers<ManagedWindow>) -> Void) {
        guard let leftovers else { return }
        report(leftovers)
        Task { @MainActor [weak leftovers] in
            try? await Task.sleep(for: AutomaticLinkGate.settling)
            leftovers?.settle(.current())
        }
    }

    /// Call before the saved links are restored, again after each of them and once they are done. `rules` are the
    /// links that remain to be restored.
    func hideLeftovers(before rules: [DurableLink] = []) {
        guard let left = leftovers else { return }
        left.cover(coversDesktop)
        let noted = left.pids
        let here = Set(rules.filter { $0.workspaces.contains(desktop.active.id) }.map(\.key))
        let held = here.isEmpty ? [] : Set(NSWorkspace.shared.runningApplications.filter { app in
            guard noted.contains(app.processIdentifier), let id = app.bundleIdentifier?.lowercased(), here.contains(id)
            else { return false }
            // Only an app with a single window gets its link back by itself.
            return ManagedWindow.ordinaryWindows(in: app).map { $0.count < 2 } ?? true
        }.map(\.processIdentifier))
        left.attempt(held: held, visit: desktop.visit, input: .current(), desk: leftoverDesk())
        if left.windows.isEmpty, !left.open { leftovers = nil }
    }

    /// The start has looked at every saved link once, so nothing more will be added to what it puts away.
    func closeLeftovers() {
        guard let left = leftovers else { return }
        left.close()
        if left.windows.isEmpty { leftovers = nil }
    }

    /// One window for each name. Nil without any.
    static func putAwayNotice(_ apps: [String], workspace: String) -> String? {
        guard !apps.isEmpty else { return nil }
        var names: [String] = []
        for app in apps where !names.contains(app) { names.append(app) }
        let rest = apps.count == 1 ? "Fönstret visas igen på sin arbetsyta eller när du tar fram det från Dock."
            : "Fönstren visas igen på sin arbetsyta eller när du tar fram dem från Dock."
        return "Lade undan \(Desktop.listed(names)), som inte hör till \(workspace). " + rest
    }

    /// What the start has put away since the last time this was asked.
    func takePutAwayNotice() -> String? {
        defer { putAwayAtStart = [] }
        return Self.putAwayNotice(putAwayAtStart, workspace: desktop.active.name)
    }

    /// Tries again with growing pauses what could not be put away at once.
    func retryLeftovers() {
        leftoverRetry?.cancel()
        guard startsUp else { return }
        leftoverRetry = Task { @MainActor [weak self] in
            do {
                try await Leftovers<ManagedWindow>.retry(covered: { self?.coversDesktop == true }, attempt: {
                    guard let self else { return false }
                    self.restoreAfterQuit()
                    if let text = self.takePutAwayNotice() { self.inform(text) }
                    return self.startsUp
                }, sleep: { try await Task.sleep(for: $0) })
            } catch { return }
            guard let self else { return }
            leftovers?.end(.late)
            leftovers = nil
            if let notedLinks { automaticLinks.count(lost: notedLinks.links.count) }
            notedLinks = nil
        }
    }

    private func leftoverDesk() -> LeftoverDesk<ManagedWindow> {
        let front = NSWorkspace.shared.frontmostApplication
        let focused = front.flatMap { try? ManagedWindow.focused(in: $0) }
        return LeftoverDesk(blocked: { [self] in
            if !desktop.linksAutomatically { return .switchedOff }
            if restoreContext() == nil || coversDesktop { return .busy }
            return NSEvent.pressedMouseButtons == 0 ? nil : .buttonDown
        }, find: ManagedWindow.find, belongs: { [self] in desktop.staysHere($0) }, inFront: { window in
            guard let front, window.belongs(to: front) else { return false }
            return focused.map { $0.same(as: window) } ?? true
        }, hide: { [self] in putAwayAgain($0) }, concealed: { (try? Desktop.concealed($0)) == true })
    }

    private func putAwayAgain(_ windows: [ManagedWindow]) {
        // Restoring a link otherwise requires that the app's only window is in view.
        let sole = Set(windows.map(\.application)).compactMap { app -> (NSRunningApplication, ManagedWindow)? in
            guard case .ready(let only) = ManagedWindow.soleWindow(in: app), windows.contains(where: { $0.same(as: only) })
            else { return nil }
            return (app, only)
        }
        quietFocus()
        desktop.hideAgain(windows)
        quietFocus()
        // A window that the start has linked already needs no link by its handle afterwards.
        for (app, only) in sole where desktop.sharing(for: only) == nil && (try? Desktop.concealed(only)) == true {
            RestoreService.shared.putAway(only, of: app)
        }
    }
}

/// Which login a process belongs to: which start of the Mac, and which login at the screen since that start.
/// Two identifiers that macOS makes, and nothing about the user.
struct LoginSession: Codable, Equatable {
    /// `kern.bootsessionuuid`, which the kernel makes anew every time the Mac starts.
    let boot: String
    /// The number of the audit session. launchd creates one when the user logs in at the screen and every app of
    /// that login runs in it. The numbers begin anew when the Mac starts, so one alone does not tell a login.
    let login: Int32

    /// The login of this process. Nothing when either part cannot be read.
    static var current: LoginSession? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        let boot = String(decoding: buffer.prefix(size).prefix { $0 != 0 }, as: UTF8.self)
        var info = auditinfo_addr_t()
        guard !boot.isEmpty, getaudit_addr(&info, Int32(MemoryLayout<auditinfo_addr_t>.size)) == 0 else { return nil }
        return LoginSession(boot: boot, login: info.ai_asid)
    }
}

/// Says that a run is working with the user's windows. Written when the run has opened its list and removed when it
/// has shown every window again. A marker that is still there at the next start means that the run ended some other
/// way: a crash, a forced quit, a power loss, or a quit where a window could not be shown and nobody could be asked.
/// Holds a process number, its start time, one word and the login it was written in. Never a name or a title.
struct SessionMarker {
    static let name = "session.json"
    private static let limit = 1024

    enum State: String, Codable {
        /// The run was at work when it ended.
        case running
        /// The run quit in order, but could not show every window and had nobody to ask.
        case unfinished
    }

    struct Content: Codable, Equatable {
        var version = 1
        let pid: Int32
        /// Kernel start time in microseconds, which tells the process from a later one with the same number.
        let started: Int64
        let state: State
        /// Absent in markers from earlier builds, and when the run could not read its own login.
        var session: LoginSession?
    }

    /// What the last run left behind.
    enum Last: Equatable {
        case nothing
        /// The process that wrote the marker is still running.
        case working(pid_t)
        case ended(State)
        /// The run ended in an earlier login, or before the Mac was last started. A logout, a restart and a
        /// shutdown end every app, so nothing that the run hid is still hidden by it.
        case earlier
    }

    let directory: URL
    private var path: String { directory.appendingPathComponent(Self.name).path }

    /// Replaces any earlier marker. The folder must exist.
    @discardableResult
    func write(_ state: State, pid: pid_t = getpid(), started: Int64, session: LoginSession? = .current) -> Bool {
        guard remove(), let data = try? JSONEncoder().encode(Content(pid: pid, started: started, state: state,
                                                                     session: session))
        else { return false }
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let written = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard written == data.count else {
            _ = remove()
            return false
        }
        return true
    }

    @discardableResult
    func remove() -> Bool { unlink(path) == 0 || errno == ENOENT }

    /// Reads without changing anything. `here` is the login of the process that asks.
    func last(me: pid_t = getpid(), started: (pid_t) -> Int64? = ProcessFacts.started,
              here: LoginSession? = .current) -> Last {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            return Self.judge(exists: errno != ENOENT, content: nil, me: me, started: started, here: here)
        }
        return Self.judge(exists: true, content: read(), me: me, started: started, here: here)
    }

    /// A marker that cannot be read still says that a run began and did not end in order. So does one that does
    /// not say which login it was written in, and one that is read by a process that cannot tell its own login:
    /// only a marker that is known to come from another login is taken to be from an earlier one.
    static func judge(exists: Bool, content: Content?, me: pid_t, started: (pid_t) -> Int64?,
                      here: LoginSession?) -> Last {
        guard exists else { return .nothing }
        guard let content, content.version == 1 else { return .ended(.running) }
        guard started(content.pid) == content.started else {
            if let then = content.session, let here, then != here { return .earlier }
            return .ended(content.state)
        }
        return content.pid == me ? .nothing : .working(content.pid)
    }

    private func read() -> Content? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o077 == 0, info.st_size > 0, info.st_size <= Self.limit else { return nil }
        var data = Data(count: Int(info.st_size))
        let count = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        return count == data.count ? try? JSONDecoder().decode(Content.self, from: data) : nil
    }
}

/// Shows hidden apps and takes minimized windows out of the Dock after a run that did not end in order. Reprise no
/// longer knows which of them it put away itself, so this covers every one, also those the user put away.
/// Bounded: nothing is asked once the time is used up, and an app that does not answer is left as it is.
struct RevealAll<App, Window> {
    struct Outcome: Equatable {
        /// Hidden apps that were asked to show themselves.
        var apps = 0
        /// Minimized windows taken out of the Dock.
        var windows = 0
        /// Apps that did not answer or refused.
        var silent = 0
        /// False when the time ran out before every app had been asked.
        var complete = true
    }

    let apps: () -> [App]
    let hidden: (App) -> Bool
    /// Returns at once. The app shows itself afterwards.
    let unhide: (App) -> Bool
    /// The windows of an app, or nothing when it did not answer in time.
    let windows: (App) -> [Window]?
    /// Nothing when the app did not answer in time.
    let minimized: (Window) -> Bool?
    let restore: (Window) -> Bool
    let now: () -> ContinuousClock.Instant

    /// Each question has a time limit of its own, so the whole takes at most `limit` and one such question.
    /// Without window control only hidden apps can be shown.
    func run(limit: Duration, windowControl: Bool) -> Outcome {
        let deadline = now() + limit
        var outcome = Outcome()
        let all = apps()
        var silent = Set<Int>()
        for (index, app) in all.enumerated() where hidden(app) {
            if unhide(app) { outcome.apps += 1 } else { silent.insert(index) }
        }
        guard windowControl else {
            outcome.silent = silent.count
            return outcome
        }
        each: for (index, app) in all.enumerated() {
            guard now() < deadline else { outcome.complete = false; break }
            guard let found = windows(app) else { silent.insert(index); continue }
            for window in found {
                guard now() < deadline else { outcome.complete = false; break each }
                // An app that stops answering is not asked again.
                guard let away = minimized(window) else { silent.insert(index); break }
                guard away else { continue }
                guard now() < deadline else { outcome.complete = false; break each }
                if restore(window) { outcome.windows += 1 } else { silent.insert(index); break }
            }
        }
        outcome.silent = silent.count
        return outcome
    }
}

extension RevealAll where App == NSRunningApplication, Window == AXUIElement {
    /// Long enough for the whole desktop, short enough to wait for.
    static var limit: Duration { .seconds(8) }
    private static var patience: Float { 0.4 }

    @MainActor static var live: RevealAll {
        RevealAll(apps: {
            NSWorkspace.shared.runningApplications.filter {
                $0.activationPolicy == .regular && $0 != .current && !$0.isTerminated
            }
        }, hidden: { $0.isHidden }, unhide: { $0.unhide() }, windows: { app in
            let application = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(application, patience)
            var value: CFTypeRef?
            switch AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value) {
            case .success:
                return (value as? [AnyObject] ?? []).compactMap { item -> AXUIElement? in
                    guard CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
                    let window = item as! AXUIElement
                    AXUIElementSetMessagingTimeout(window, patience)
                    return window
                }
            // An app without windows says so in one of these ways.
            case .noValue, .attributeUnsupported: return []
            default: return nil
            }
        }, minimized: { window in
            var value: CFTypeRef?
            switch AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value) {
            case .success: return value as? Bool ?? false
            // The app has stopped answering.
            case .cannotComplete: return nil
            // A window that cannot be minimized, or one that closed meanwhile.
            default: return false
            }
        }, restore: {
            AXUIElementSetAttributeValue($0, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success
        }, now: { .now })
    }
}

/// What the start says and does about a run that did not end in order.
enum LastRun {
    enum Choice: Equatable { case reveal, leave }
    typealias Reveal = RevealAll<NSRunningApplication, AXUIElement>
    typealias Outcome = Reveal.Outcome

    static let buttons = ["Visa alla fönster", "Låt dem vara"]

    static func title(_ state: SessionMarker.State) -> String {
        switch state {
        case .running: "Reprise avslutades oväntat"
        case .unfinished: "Reprise avslutades innan alla fönster hade visats"
        }
    }

    /// Says what the first button does, and that it also covers what the user put away.
    static func message(windowControl: Bool) -> String {
        let state = "Appar kan fortfarande vara dolda och fönster kan ligga kvar i Dock. Reprise vet inte längre vilka "
            + "det själv lade undan och vilka du har dolt eller minimerat."
        let action = windowControl
            ? "Visa alla fönster visar därför alla dolda appar och tar fram alla minimerade fönster, även dem du själv "
                + "har lagt undan. Det tar högst tio sekunder. En app som inte svarar hoppas över. Inget stängs."
            : "Visa alla fönster visar därför alla dolda appar, även dem du själv har dolt. Minimerade fönster ligger "
                + "kvar i Dock, eftersom Reprise saknar behörighet för fönsterstyrning. Inget stängs."
        return state + "\n\n" + action
    }

    static func notice(_ outcome: Outcome, windowControl: Bool) -> String {
        let apps = outcome.apps == 1 ? "1 dold app" : "\(outcome.apps) dolda appar"
        var parts: [String]
        if !windowControl {
            parts = [outcome.apps == 0 ? "Inga dolda appar hittades." : "Visade \(apps).",
                     "Minimerade fönster ligger kvar i Dock."]
        } else if outcome.apps == 0, outcome.windows == 0 {
            parts = ["Inga dolda appar eller minimerade fönster hittades."]
        } else {
            parts = ["Visade \(apps) och tog fram \(outcome.windows) fönster ur Dock."]
        }
        if outcome.silent > 0 { parts.append(outcome.silent == 1 ? "1 app svarade inte." : "\(outcome.silent) appar svarade inte.") }
        if !outcome.complete { parts.append("Tiden tog slut. Titta i Dock efter resten.") }
        return parts.joined(separator: " ")
    }

    /// Asks, acts on the answer and then forgets the marker. Without an answer the marker stays, so the next
    /// start asks again. Returns what to tell the user afterwards.
    static func settle(_ state: SessionMarker.State, windowControl: Bool,
                       ask: (_ title: String, _ message: String) -> Choice?,
                       reveal: () -> Outcome, forget: () -> Void) -> String? {
        guard let choice = ask(title(state), message(windowControl: windowControl)) else { return nil }
        // Forgotten only when the windows have been shown. A reveal that is cut off is offered again.
        defer { forget() }
        return choice == .reveal ? notice(reveal(), windowControl: windowControl) : nil
    }
}
