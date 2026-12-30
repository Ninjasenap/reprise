import Carbon.HIToolbox
import Foundation

/// User-selected keys for the fixed actions in `HotKeys.bindings`, in the same order.
nonisolated struct ShortcutSettings: Codable, Equatable, Sendable {
    nonisolated enum Modifiers: String, Codable, CaseIterable, Sendable {
        case hyper, controlCommand, controlOption, controlShiftCommand, controlOptionCommand

        var label: String {
            switch self {
            case .hyper: "Hyper"
            case .controlCommand: "Control + Command"
            case .controlOption: "Control + Option"
            case .controlShiftCommand: "Control + Shift + Command"
            case .controlOptionCommand: "Control + Option + Command"
            }
        }

        fileprivate var mask: UInt32 {
            switch self {
            case .hyper: HotKeys.hyper
            case .controlCommand: UInt32(controlKey | cmdKey)
            case .controlOption: UInt32(controlKey | optionKey)
            case .controlShiftCommand: UInt32(controlKey | shiftKey | cmdKey)
            case .controlOptionCommand: UInt32(controlKey | optionKey | cmdKey)
            }
        }
    }

    nonisolated struct Choice: Codable, Equatable, Sendable {
        var key: String
        var modifiers: Modifiers
    }

    nonisolated enum Problem: LocalizedError, Equatable {
        case wrongCount(expected: Int, actual: Int)
        case unknownKey(action: String, key: String)
        case reserved(action: String)
        case conflict(name: String, first: String, second: String)
        case invalidSet
        case unavailable(names: [String], restored: Bool)

        var errorDescription: String? {
            switch self {
            case let .wrongCount(expected, actual):
                return "Kortkommandona är ofullständiga. "
                    + "\(expected) val behövs men \(actual) hittades."
            case let .unknownKey(action, key):
                return "Tangenten \"\(key)\" kan inte användas för \"\(action)\". "
                    + "Välj A till Z, 0 till 9 eller Tab."
            case let .reserved(action):
                return "Hyper + V är reserverat och kan inte användas för \"\(action)\"."
            case let .conflict(name, first, second):
                return "\(name) används för både \"\(first)\" och \"\(second)\". "
                    + "Välj olika kortkommandon."
            case .invalidSet:
                return "Kortkommandona krockar med varandra eller med ett reserverat kortkommando."
            case let .unavailable(names, restored):
                let outcome = restored
                    ? "De tidigare kortkommandona gäller igen."
                    : "Alla tidigare kortkommandon kunde inte återställas."
                // macOS reports no error for a chord that another app holds, so no cause is guessed here.
                return "Kunde inte aktivera \(names.joined(separator: ", ")). "
                    + "macOS tog inte emot \(names.count == 1 ? "kortkommandot" : "kortkommandona"). " + outcome
            }
        }
    }

    var choices: [Choice]

    init(choices: [Choice]) {
        self.choices = choices
    }

    static let keys: [String] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".map { String($0) } + ["Tab"]

    /// Descriptions aligned with `HotKeys.bindings`.
    static let actions: [String] = HotKeys.bindings.map { action(for: $0.id) }

    /// Registration succeeds also when another app holds the same chord, so the settings can never show that.
    static let undetectedNote = "Reprise får inget besked om en annan app redan använder samma tangenter. "
        + "Prova kortkommandot när du har sparat."

    /// For a saved shortcut that macOS refused. The cause is not known, so none is named.
    static func refusedNote(_ choice: Choice) -> String {
        "Det sparade kortkommandot \(choice.modifiers.label) + \(choice.key) kunde inte aktiveras. "
            + "macOS tog inte emot det. Välj ett annat kortkommando."
    }

    /// What Hyper stands for, since nearly every default uses it.
    static let hyperExplanation = "Hyper är Control, Option, Shift och Command (⌃⌥⇧⌘) nedtryckta samtidigt."

    /// A second shortcut for an action that already has one, by the stable id of its binding, with the id of the
    /// shortcut it repeats.
    static let alternates: [UInt32: UInt32] = [9: 2, 13: 8]

    /// The rows of the settings as positions in `choices`: the registry's order, with each alternate directly below
    /// the shortcut it repeats. Only the order on screen differs. Saved choices keep the registry's order.
    static let rowOrder: [Int] = rowOrder(of: HotKeys.bindings.map(\.id))

    static func rowOrder(of ids: [UInt32]) -> [Int] {
        var order: [Int] = []
        // An alternate whose shortcut is missing keeps its own place, so no row is ever lost.
        for (index, id) in ids.enumerated() where alternates[id].map(ids.contains) != true {
            order.append(index)
            order += ids.indices.filter { alternates[ids[$0]] == id }
        }
        return order
    }

    static var defaults: ShortcutSettings {
        ShortcutSettings(choices: HotKeys.bindings.map { binding in
            guard let key = keys.first(where: { keyCodes[$0] == binding.keyCode }),
                  let modifiers = Modifiers.allCases.first(where: { $0.mask == binding.modifiers })
            else { preconditionFailure("Unsupported default shortcut for ID \(binding.id)") }
            return Choice(key: key, modifiers: modifiers)
        })
    }

    /// Validates the complete set and derives physical key codes and display names.
    func bindings() throws -> [HotKeys.Binding] {
        let registry = HotKeys.bindings
        guard choices.count == registry.count else {
            throw Problem.wrongCount(expected: registry.count, actual: choices.count)
        }

        var result: [HotKeys.Binding] = []
        for (index, choice) in choices.enumerated() {
            let action = Self.actions[index]
            guard let keyCode = Self.keyCodes[choice.key] else {
                throw Problem.unknownKey(action: action, key: choice.key)
            }
            if choice.modifiers == .hyper, keyCode == UInt32(kVK_ANSI_V) {
                throw Problem.reserved(action: action)
            }
            let name = "\(choice.modifiers.label) + \(choice.key)"
            if let other = choices[..<index].firstIndex(of: choice) {
                throw Problem.conflict(name: name, first: Self.actions[other], second: action)
            }
            result.append(HotKeys.Binding(
                id: registry[index].id,
                name: name,
                keyCode: keyCode,
                modifiers: choice.modifiers.mask
            ))
        }
        guard HotKeys.isValid(result) else { throw Problem.invalidSet }
        return result
    }

    /// Registers and persists a proposed set, or restores the current registration.
    /// `register` replaces the whole installed set and returns the IDs that failed.
    /// `report` receives the IDs missing from the set that is installed afterwards.
    @MainActor
    static func apply(
        _ proposed: ShortcutSettings,
        replacing current: ShortcutSettings,
        previousFailures: [UInt32],
        register: ([HotKeys.Binding]) -> [UInt32],
        persist: () throws -> Void,
        report: ([UInt32]) -> Void
    ) throws {
        let next = try proposed.bindings()
        let original = try current.bindings()
        let known = Set(previousFailures)

        let failures = register(next)
        let failed = Set(failures)

        // A known failure on an unchanged chord must not block unrelated edits.
        let blocked = next.filter { binding in
            failed.contains(binding.id)
                && !(known.contains(binding.id) && original.contains(binding))
        }
        guard blocked.isEmpty else {
            let missing = register(original)
            report(missing)
            throw Problem.unavailable(
                names: blocked.map { "\($0.name) (\(action(for: $0.id)))" },
                restored: Set(missing).isSubset(of: known)
            )
        }

        do {
            try persist()
        } catch {
            report(register(original))
            throw error
        }
        report(failures)
    }

    private static func action(for id: UInt32) -> String {
        switch id {
        case 1: "Visa Krans medan tangenten hålls nere"
        case 2: "Öppna eller stäng Krans"
        case 3: "Placera fönstret i huvudzonen"
        case 4: "Ordna i halvor"
        case 5: "Ordna i 30/40/30"
        case 6: "Ångra senaste placeringen"
        case 7: "Koppla fönstret till arbetsytan eller lossa det"
        case 8: "Sök arbetsyta"
        case 9: "Öppna eller stäng Krans (alternativ)"
        case 10: "Ordna i fyra kolumner"
        case 11: "Ordna i sex zoner"
        case 12: "Fäst fönstret på alla arbetsytor eller lossa det"
        case 13: "Sök arbetsyta (alternativ)"
        case 14: "Välj zon för fönstret"
        case 15: "Tillbaka till föregående arbetsyta"
        case 16: "Växla mellan fönster"
        default: preconditionFailure("Missing action description for shortcut ID \(id)")
        }
    }

    // Physical ANSI positions, independent of the active keyboard layout.
    private static let keyCodes: [String: UInt32] = {
        let codes: [Int] = [
            kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F,
            kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L,
            kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R,
            kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
            kVK_ANSI_Y, kVK_ANSI_Z,
            kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4,
            kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
            kVK_Tab
        ]
        return Dictionary(uniqueKeysWithValues: zip(keys, codes.map { UInt32($0) }))
    }()
}
