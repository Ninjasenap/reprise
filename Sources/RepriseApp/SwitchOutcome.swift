import Foundation

/// What a zone placement did, in counts only. No window, app or frame.
struct ZoneOutcome: Equatable, Sendable {
    /// Moved into its zone now, and the app confirmed a frame.
    var placed = 0
    /// Already in its zone, or as close as the app has let it come before.
    var inPlace = 0
    /// Left where the user put it by hand. Only outside a switch.
    var keptByHand = 0
    /// Minimized, hidden with its app or still on its way back. Nothing was written.
    var waiting = 0
    /// The frame could not be read, the app refused the zone or the choice changed meanwhile.
    var refused = 0
    /// The zone names a display that is not connected, or a layout with another structure.
    var unusable = 0
    /// New input stopped the placement before every window had been tried.
    var interrupted = false
    /// The placement never started, although the workspace has zones.
    var skipped = false

    var isEmpty: Bool { self == ZoneOutcome() }
}

/// What a committed switch did about focus and zones. It is enough to tell which branch the switch took, and it
/// never claims more than was read back.
struct SwitchOutcome: Equatable, Sendable {
    enum Focus: Equatable, Sendable {
        /// No window to focus: the workspace is empty or all its windows are minimized.
        case nothingToFocus
        /// The app answered that it is frontmost with this window focused, at the given read.
        case confirmed(reads: Int)
        /// New input came first. Nothing more was asked.
        case interrupted
        /// The window could not be read, raised or activated. No confirmation was asked for.
        case refused
        /// The activation was sent, but the app did not confirm it within the bound. `answered` is false if the
        /// last read gave no usable answer at all.
        case unconfirmed(reads: Int, answered: Bool)

        var settled: Bool {
            switch self {
            case .nothingToFocus, .confirmed: true
            case .interrupted, .refused, .unconfirmed: false
            }
        }
    }

    var focus: Focus
    var zones: ZoneOutcome

    /// Zones do not depend on focus. Each window is checked by itself before it is moved, and new input stops the
    /// placement on its own. Only input that has already arrived keeps the placement from starting.
    static func placesZones(after focus: Focus) -> Bool { focus != .interrupted }

    /// True if something is left for the user to check. A window that waits for its zone is said, but it can be
    /// one that the user has minimized, which is no failure.
    var needsAttention: Bool {
        !focus.settled || zones.refused > 0 || zones.unusable > 0 || zones.interrupted || zones.skipped
    }

    /// For the user, in full sentences. Nil if there is nothing to say.
    var warning: String? {
        var parts: [String] = []
        switch focus {
        case .nothingToFocus, .confirmed: break
        case .interrupted: parts.append("Ny inmatning avbröt bytet innan fokus och zoner var klara.")
        case .refused, .unconfirmed: parts.append("Fokus kunde inte bekräftas.")
        }
        if zones.interrupted, focus != .interrupted { parts.append("Ny inmatning avbröt placeringen i zoner.") }
        if zones.refused > 0 {
            parts.append("\(zones.refused) fönster kunde inte placeras i "
                + (zones.refused == 1 ? "sin zon." : "sina zoner."))
        }
        if zones.waiting > 0 {
            parts.append(zones.waiting == 1
                ? "1 fönster är minimerat eller dolt och väntar på sin zon."
                : "\(zones.waiting) fönster är minimerade eller dolda och väntar på sina zoner.")
        }
        if zones.unusable > 0 {
            parts.append("\(zones.unusable) fönster har en zon på en skärm eller i en layout som inte finns nu.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Which branch the switch took, for whoever has to find a fault afterwards. Counts only.
    var trace: String {
        func readings(_ count: Int) -> String { "\(count) läsning" + (count == 1 ? "" : "ar") }
        let focusText: String
        switch focus {
        case .nothingToFocus: focusText = "Inget fönster att ge fokus."
        case .confirmed(let reads): focusText = "Fokus bekräftat efter \(readings(reads))."
        case .interrupted: focusText = "Fokus avbröts av ny inmatning."
        case .refused: focusText = "Fönstret som skulle få fokus gick inte att aktivera."
        case .unconfirmed(let reads, let answered):
            focusText = "Fokus obekräftat efter \(readings(reads)), appen svarade "
                + (answered ? "men var inte främst." : "inte.")
        }
        var parts: [String] = []
        if zones.placed > 0 { parts.append("\(zones.placed) " + (zones.placed == 1 ? "flyttad" : "flyttade")) }
        if zones.inPlace > 0 { parts.append("\(zones.inPlace) redan på plats") }
        if zones.keptByHand > 0 { parts.append("\(zones.keptByHand) kvar efter handflytt") }
        if zones.refused > 0 { parts.append("\(zones.refused) " + (zones.refused == 1 ? "nekad" : "nekade")) }
        if zones.waiting > 0 { parts.append("\(zones.waiting) väntar") }
        if zones.unusable > 0 { parts.append("\(zones.unusable) utan skärm eller layout") }
        if zones.interrupted { parts.append("avbrutet av ny inmatning") }
        let zoneText: String
        if zones.skipped { zoneText = "hoppades över" }
        else if parts.isEmpty { zoneText = "inga att placera" }
        else { zoneText = parts.joined(separator: ", ") }
        return focusText + " Zoner: " + zoneText + "."
    }
}

/// What a switch that an assistant asked for says. The notice and the reply start alike, so a warning can never
/// be replaced by the plain confirmation. Only the reply carries the trace.
struct AssistantSwitchReport: Equatable, Sendable {
    /// For the notice and for the record of the latest request.
    let text: String
    /// Only for the assistant, after `text`. Empty without an outcome.
    let suffix: String
    let kind: StatusNotice.Kind

    /// For the assistant.
    var reply: String { text + suffix }

    /// `left` counts the windows that the switch could not hide or show.
    init(summary: String, outcome: SwitchOutcome?, left: Int = 0) {
        let unmoved = left > 0 ? "\(left) fönster kunde inte döljas eller visas." : nil
        guard let outcome else {
            text = [summary, unmoved].compactMap { $0 }.joined(separator: " ")
            suffix = ""
            kind = left > 0 ? .warning : .neutral
            return
        }
        text = [summary, outcome.warning, unmoved].compactMap { $0 }.joined(separator: " ")
        suffix = " Förlopp: " + outcome.trace
        kind = outcome.needsAttention || left > 0 ? .warning : .neutral
    }

    /// Only the trace, for an action that goes on to place the windows itself and says how that went.
    init(trace outcome: SwitchOutcome?) {
        text = ""
        suffix = outcome.map { " Förlopp vid bytet: " + $0.trace } ?? ""
        kind = .neutral
    }
}
