import Foundation
import RepriseMac

/// Why a window that came forward was not linked. Fixed codes, so that the log never needs a name or a title.
enum LinkRefusalCode: String, CaseIterable {
    case switchedOff, noInput, oldInput, settling, reopened, leftFront, noAnswer, standing, busy
    case workspaceChanged, alreadyLinked, pinned, projectBrowser, otherDocument, dialog, interrupted, failed

    var text: String {
        switch self {
        case .switchedOff: "Automatisk koppling är av"
        case .noInput: "Inget klick eller tangenttryck sedan Reprise eller macOS bytte fönster"
        case .oldInput: "Senaste klicket eller tangenttrycket var för länge sedan"
        case .settling: "Fokus flyttades av något som Reprise just gjorde"
        case .reopened: "Reprise höll på att öppna appen"
        case .leftFront: "Fönstret låg inte kvar längst fram"
        case .noAnswer: "Appen svarade inte eller visade inget vanligt fönster"
        case .standing: "Fönstret låg redan längst fram"
        case .busy: "En meny, dialog eller dragning var öppen för länge"
        case .workspaceChanged: "Arbetsytan byttes"
        case .alreadyLinked: "Redan kopplat"
        case .pinned: "Fäst på alla arbetsytor"
        case .projectBrowser: "Arbetsytans eget Edge-fönster"
        case .otherDocument: "Dokumentet hör till en annan arbetsyta"
        case .dialog: "Dialogruta"
        case .interrupted: "Ett kommando i Reprise kom emellan"
        case .failed: "Kopplingen misslyckades"
        }
    }
}

/// What happened to a window that quitting had brought back, when Reprise started again.
enum LeftoverCode: String, CaseIterable {
    case putAway, visited, workspaceChanged, late, held, notFound, inFront, linkedHere, buttonDown, busy, noEffect
    case switchedOff, unreadable

    var text: String {
        switch self {
        case .putAway: "Lades undan igen"
        case .visited: "Du hade valt appen"
        case .workspaceChanged: "Arbetsytan byttes"
        case .late: "Tiden gick ut"
        case .held: "Väntade på en sparad koppling eller ett sent klick"
        case .notFound: "Fönstret hittades inte eller kunde inte skiljas från ett annat"
        case .inFront: "Fönstret låg längst fram, eller så gick det inte att avgöra"
        case .linkedHere: "Hör hit eller är fäst"
        case .buttonDown: "En musknapp var nedtryckt"
        case .busy: "Reprise var upptaget eller saknade åtkomst"
        case .noEffect: "Fönstret gick inte att lägga undan"
        case .switchedOff: "Automatisk koppling är av"
        case .unreadable: "Sparade kopplingar kunde inte läsas"
        }
    }
}

extension NoteGap {
    var text: String {
        switch self {
        case .noAnswer: "Appen svarade inte"
        case .sibling: "Ett annat fönster i appen svarade inte"
        case .noSurface: "macOS visade inget fönster på samma plats"
        case .alike: "Gick inte att skilja från ett annat fönster"
        case .noLaunchDate: "Appens starttid är okänd"
        case .outOfView: "Kom inte fram igen"
        case .otherLinks: "Ser ut som ett fönster med andra kopplingar"
        case .pinned: "Fäst på alla arbetsytor, sparas aldrig"
        case .projectBrowser: "Arbetsytans eget Edge-fönster, sparas aldrig"
        }
    }
}

/// What the latest attempt to restore a saved app's links after a start or a switch came to.
enum RestoreCode: String, CaseIterable {
    case linked, alreadyLinked, notRunning, copies, location, opening, unlinked, concealed, busy, signature, several
    case noWindow, interrupted, refused

    var text: String {
        switch self {
        case .linked: "Kopplades"
        case .alreadyLinked: "Hade redan ett kopplat fönster"
        case .notRunning: "Appen är inte igång"
        case .copies: "Appen kör i flera exemplar"
        case .location: "Appen ligger inte i en mapp för program, eller har inget eget fönster"
        case .opening: "Reprise höll på att öppna appen"
        case .unlinked: "Du har kopplat loss appen, eller så finns arbetsytan inte kvar"
        case .concealed: "Appen är dold eller har alla fönster i Dock"
        case .busy: "Reprise var upptaget eller saknade åtkomst"
        case .signature: "Appens signatur stämde inte"
        case .several: "Appen har flera fönster"
        case .noWindow: "Inget fönster gick att bekräfta"
        case .interrupted: "Något ändrades under tiden"
        case .refused: "Kopplingen misslyckades"
        }
    }
}

/// The latest outcomes of automatic linking. In memory only: time, code and the workspace's position.
struct LinkLog {
    struct Entry: Equatable {
        let date: Date
        /// Nil for a window that was linked.
        let code: LinkRefusalCode?
        let workspace: Int
    }

    static let limit = 500
    private(set) var entries: [Entry] = []
    /// Counts only.
    private(set) var leftovers: [LeftoverCode: Int] = [:]

    /// The latest outcome for each saved app. The report only counts them.
    private var restores: [String: RestoreCode] = [:]
    /// Windows from before the restart that got their own links back, and those that were not found.
    private(set) var returned = 0, lost = 0
    /// Linked windows that the latest quit left out, by reason.
    var missed: [NoteGap: Int] = [:]

    mutating func add(_ code: RestoreCode, for key: String) { restores[key] = code }

    mutating func add(returned: Int = 0, lost: Int = 0) {
        self.returned += returned
        self.lost += lost
    }

    mutating func add(_ code: LeftoverCode) { leftovers[code, default: 0] += 1 }

    mutating func add(_ code: LinkRefusalCode?, workspace: Int, date: Date = Date()) {
        entries.append(Entry(date: date, code: code, workspace: workspace))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    /// Counts for each outcome, with the workspaces as numbers from 1.
    var report: String {
        let tidied = LeftoverCode.allCases.compactMap { code in leftovers[code].map { "\(code.text): \($0)" } }
        let restored = RestoreCode.allCases.compactMap { code -> String? in
            let count = restores.values.filter { $0 == code }.count
            return count == 0 ? nil : "\(code.text): \(count)"
        }
        var parts = [links]
        if returned + lost > 0 {
            parts += ["", "Kopplade fönster från före omstarten:", "Samma koppling igen: \(returned)",
                      "Hittades inte eller kunde inte skiljas från ett annat: \(lost)"]
        }
        let left = NoteGap.allCases.compactMap { gap in missed[gap].map { "\(gap.text): \($0)" } }
        if !left.isEmpty { parts += ["", "Kopplade fönster som inte noterades vid avslutet:"] + left }
        if !restored.isEmpty { parts += ["", "Sparade appar, senaste försöket:"] + restored }
        if !tidied.isEmpty { parts += ["", "Fönster som skulle läggas undan efter omstart:"] + tidied }
        return parts.joined(separator: "\n")
    }

    private var links: String {
        guard !entries.isEmpty else { return "Inget fönster har prövats sedan Reprise startade." }
        func line(_ title: String, _ found: [Entry]) -> String {
            let places = Dictionary(grouping: found, by: \.workspace).sorted { $0.key < $1.key }
                .map { "arbetsyta \($0.key + 1): \($0.value.count)" }
            return "\(title): \(found.count) (\(places.joined(separator: ", ")))"
        }
        let linked = entries.filter { $0.code == nil }
        let refused = LinkRefusalCode.allCases.compactMap { code -> (Int, String)? in
            let found = entries.filter { $0.code == code }
            return found.isEmpty ? nil : (found.count, line(code.text, found))
        }.sorted { $0.0 > $1.0 }.map(\.1)
        return ([line("Kopplade", linked)] + refused).joined(separator: "\n")
    }
}

enum LinkOutcome: Equatable {
    /// With the text to show.
    case linked(String)
    case refused(LinkRefusalCode)
    /// The app may answer in a moment.
    case retry(LinkRefusalCode)
}

enum LinkVerdict: Equatable { case accept, wait, refuse(LinkRefusalCode) }

/// Follows one window from the moment it comes forward until it is linked or refused. An answer that is missing is
/// asked for again. Knows nothing about workspaces, so it behaves the same on all of them.
@MainActor
struct LinkCheck<Window> {
    enum Place { case here, own, gone, changed }

    /// Before the first look and between two looks at the same window. Together about 0.7 seconds.
    static var settle: Duration { .milliseconds(250) }
    static var dwell: Duration { .milliseconds(450) }
    static var pace: Duration { .milliseconds(150) }
    /// Missing answers in a row, about two seconds.
    static var misses: Int { 14 }
    /// Looks while a menu, dialog or drag is in progress, about 30 seconds.
    static var waits: Int { 200 }

    /// Whether the user's input can have brought the window forward.
    var judge: () -> LinkVerdict
    var place: () -> Place
    var busy: () -> Bool
    var focused: () -> Window?
    var same: (Window, Window) -> Bool
    /// The window was in front already when the workspace became active or Reprise's own dialog opened.
    var standing: (Window) -> Bool
    var link: (Window) -> LinkOutcome
    var pause: (Duration) async throws -> Void

    func run() async -> LinkOutcome {
        do {
            try await pause(Self.settle)
            while true {
                let verdict = judge()
                if case .refuse(let code) = verdict { return .refused(code) }
                if verdict == .accept { break }
                try await pause(Self.pace)
            }
            var candidate: Window?
            var misses = 0, waits = 0
            func missed(_ code: LinkRefusalCode) async throws -> LinkOutcome? {
                misses += 1
                guard misses < Self.misses else { return .refused(code) }
                try await pause(Self.pace)
                return nil
            }
            while true {
                let place = place()
                if place == .changed { return .refused(.workspaceChanged) }
                if place == .own || busy() {
                    waits += 1
                    guard waits < Self.waits else { return .refused(.busy) }
                    try await pause(Self.pace)
                    continue
                }
                // Another app cancels the check when it comes forward, so this is only a late answer from macOS.
                guard place == .here, let found = focused() else {
                    if let end = try await missed(place == .gone ? .leftFront : .noAnswer) { return end }
                    continue
                }
                guard let known = candidate, same(known, found) else {
                    if standing(found) { return .refused(.standing) }
                    candidate = found
                    misses = 0
                    try await pause(Self.dwell)
                    continue
                }
                let outcome = link(found)
                guard case .retry(let code) = outcome else { return outcome }
                if let end = try await missed(code) { return end }
            }
        } catch { return .refused(.leftFront) }
    }
}

/// The first press of the link command on a window that is linked already. Only the same window on the same
/// workspace within the time limit unlinks.
struct UnlinkRequest<Window> {
    static var limit: Duration { .seconds(3) }
    private var pending: (window: Window, workspace: UUID, until: ContinuousClock.Instant)?

    /// True if this press confirms. Otherwise it becomes the first one.
    mutating func confirm(_ window: Window, in workspace: UUID, now: ContinuousClock.Instant = .now,
                          same: (Window, Window) -> Bool) -> Bool {
        if let pending, pending.workspace == workspace, now < pending.until, same(pending.window, window) {
            self.pending = nil
            return true
        }
        pending = (window, workspace, now + Self.limit)
        return false
    }

    /// Going to another app, or even returning to this one, ends the request.
    mutating func activated() { pending = nil }

    /// Another window has been chosen in between.
    mutating func seen(_ window: Window, same: (Window, Window) -> Bool) {
        if let pending, !same(pending.window, window) { self.pending = nil }
    }
}
