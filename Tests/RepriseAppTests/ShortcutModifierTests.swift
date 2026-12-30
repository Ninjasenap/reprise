import Testing
@testable import RepriseApp

/// The same order every run, so that a failure can be found again.
private struct Sequence: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

@MainActor
@Suite("One set of modifiers for every shortcut")
struct ShortcutModifierTests {
    private typealias Modifiers = ShortcutSettings.Modifiers

    private static func index(of id: UInt32) throws -> Int {
        try #require(HotKeys.bindings.firstIndex { $0.id == id })
    }

    private static func name(_ id: UInt32, in settings: ShortcutSettings) throws -> String {
        try #require(try settings.bindings().first { $0.id == id }).name
    }

    @Test func theDefaultsAlreadyUseHyperSoHyperChangesNothing() throws {
        let bulk = ShortcutSettings.defaults.settingModifiers(.hyper)
        #expect(bulk.settings == .defaults)
        // The dial's second shortcut has the same key as the first, so it keeps its own.
        #expect(bulk.kept == [try Self.index(of: 9)])
        #expect(bulk.reserved.isEmpty)
        #expect(ShortcutSettings.defaults.commonModifiers == .hyper)
    }

    @Test(arguments: ShortcutSettings.Modifiers.allCases)
    func everyChoiceGivesAValidSetWithTheSameKeys(modifiers: ShortcutSettings.Modifiers) throws {
        let bulk = ShortcutSettings.defaults.settingModifiers(modifiers)
        #expect(try bulk.settings.bindings().count == HotKeys.bindings.count)
        #expect(bulk.settings.choices.map(\.key) == ShortcutSettings.defaults.choices.map(\.key))
        // Every row has the modifiers, except the ones that the result names.
        let named = Set(bulk.kept + bulk.reserved)
        for (index, choice) in bulk.settings.choices.enumerated() {
            #expect((choice.modifiers == modifiers) != named.contains(index), "\(index)")
        }
        #expect(bulk.settings.commonModifiers == modifiers)
        #expect(bulk.settings.choices.filter { $0.modifiers == modifiers }.count == 15)
        // Asking again changes nothing more.
        #expect(bulk.settings.settingModifiers(modifiers).settings == bulk.settings)
    }

    @Test func theDialsTwoShortcutsNeverBecomeEqual() throws {
        let option = ShortcutSettings.defaults.settingModifiers(.controlOption).settings
        #expect(try Self.name(2, in: option) == "Control + Option + K")
        #expect(try Self.name(9, in: option) == "Control + Command + K")
        #expect(try Self.name(7, in: option) == "Control + Option + W")
        #expect(try Self.name(16, in: option) == "Control + Option + Tab")

        // The second shortcut has the chosen modifiers already. It takes the ones that the first gave up.
        let command = ShortcutSettings.defaults.settingModifiers(.controlCommand).settings
        #expect(try Self.name(2, in: command) == "Control + Command + K")
        #expect(try Self.name(9, in: command) == "Hyper + K")

        // Search has two shortcuts with different keys, so both change.
        #expect(try Self.name(8, in: option) == "Control + Option + E")
        #expect(try Self.name(13, in: option) == "Control + Option + F")
    }

    @Test func hyperPlusVStaysReserved() throws {
        let row = try Self.index(of: 3)
        var custom = ShortcutSettings.defaults
        custom.choices[row] = .init(key: "V", modifiers: .controlOption)
        _ = try custom.bindings()

        let hyper = custom.settingModifiers(.hyper)
        #expect(hyper.settings == custom)
        #expect(hyper.reserved == [row])
        #expect(try hyper.settings.bindings().count == 16)

        // With other modifiers V is a key like any other.
        let command = custom.settingModifiers(.controlShiftCommand)
        #expect(command.settings.choices[row] == .init(key: "V", modifiers: .controlShiftCommand))
        #expect(command.reserved.isEmpty)
    }

    @Test func aValidSetStaysValidWhateverItHolds() throws {
        // Few keys, so that most rows share their key with others.
        let keys = ["K", "V", "A", "7", "Tab"]
        let pairs = keys.flatMap { key in Modifiers.allCases.map { ShortcutSettings.Choice(key: key, modifiers: $0) } }
            .filter { !($0.key == "V" && $0.modifiers == .hyper) }
        var sequence = Sequence(state: 20261230)
        for round in 0..<300 {
            let settings = ShortcutSettings(choices: Array(pairs.shuffled(using: &sequence).prefix(HotKeys.bindings.count)))
            _ = try settings.bindings()
            for modifiers in Modifiers.allCases {
                let bulk = settings.settingModifiers(modifiers)
                #expect(throws: Never.self, "round \(round), \(modifiers)") { _ = try bulk.settings.bindings() }
                #expect(bulk.settings.choices.map(\.key) == settings.choices.map(\.key))
                #expect(bulk.settings.settingModifiers(modifiers).settings == bulk.settings)
                // One row for each key has the modifiers, unless it would be Hyper + V.
                for key in keys where !(key == "V" && modifiers == .hyper) {
                    let rows = bulk.settings.choices.filter { $0.key == key }
                    #expect(rows.isEmpty || rows.filter { $0.modifiers == modifiers }.count == 1)
                }
            }
        }
    }

    @Test func theSummarySaysHowManyAndNamesTheRest() throws {
        let option = ShortcutSettings.defaults.settingModifiers(.controlOption)
        #expect(ShortcutSettings.summary(of: option, modifiers: .controlOption)
            == "15 av 16 kortkommandon använder Control + Option. \"Öppna eller stäng Krans (alternativ)\" har "
            + "Control + Command + K, eftersom två kortkommandon inte kan vara lika.")

        var custom = ShortcutSettings.defaults
        custom.choices[try Self.index(of: 3)] = .init(key: "V", modifiers: .controlOption)
        custom.choices[try Self.index(of: 9)] = .init(key: "J", modifiers: .controlCommand)
        let hyper = custom.settingModifiers(.hyper)
        #expect(ShortcutSettings.summary(of: hyper, modifiers: .hyper)
            == "15 av 16 kortkommandon använder Hyper. \"Placera fönstret i huvudzonen\" har Control + Option + V, "
            + "eftersom Hyper + V är reserverat.")

        // Nothing is left over when every row could take the modifiers.
        custom.choices[try Self.index(of: 3)] = .init(key: "1", modifiers: .hyper)
        #expect(ShortcutSettings.summary(of: custom.settingModifiers(.controlOption), modifiers: .controlOption)
            == "16 av 16 kortkommandon använder Control + Option.")
    }

    @Test func theSettingsChangeOnlyTheDraftAndSayWhenItApplies() throws {
        let saved = ShortcutSettings.defaults
        // Nothing to do, so the button is off.
        #expect(ShortcutSettings.changingAll(to: .hyper, in: saved, saved: saved) == nil)

        let change = try #require(ShortcutSettings.changingAll(to: .controlOption, in: saved, saved: saved))
        #expect(change.settings == saved.settingModifiers(.controlOption).settings)
        #expect(change.text.hasPrefix("15 av 16 kortkommandon använder Control + Option."))
        #expect(change.text.hasSuffix(" Ändringen gäller när du sparar."))
        // The saved set was a value given in, and nothing was registered or written to reach the draft.
        #expect(saved == .defaults)

        // Back to what is saved, there is nothing left to save.
        let back = try #require(ShortcutSettings.changingAll(to: .hyper, in: change.settings, saved: saved))
        #expect(back.settings == saved)
        #expect(back.text.hasSuffix(" Det är det som är sparat."))
        #expect(ShortcutSettings.changingAll(to: .controlOption, in: change.settings, saved: saved) == nil)
    }

    @Test func theMostUsedModifiersAreOfferedFirst() throws {
        var mixed = ShortcutSettings.defaults
        for index in mixed.choices.indices.prefix(9) { mixed.choices[index].modifiers = .controlOptionCommand }
        #expect(mixed.commonModifiers == .controlOptionCommand)
        // A tie goes to the first in the list of choices.
        var tie = ShortcutSettings.defaults
        for index in tie.choices.indices { tie.choices[index].modifiers = index < 8 ? .controlOption : .controlCommand }
        #expect(tie.commonModifiers == .controlCommand)
        #expect(ShortcutSettings(choices: []).commonModifiers == .hyper)
    }
}
