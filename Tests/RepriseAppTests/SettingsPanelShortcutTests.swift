import Carbon.HIToolbox
import RepriseCore
import Testing
@testable import RepriseApp

@MainActor
@Suite("Shortcut settings")
struct SettingsPanelShortcutTests {
    private typealias Problem = ShortcutSettings.Problem

    private static let customName = "Control + Option + Command + J"

    private static func index(of id: UInt32) throws -> Int {
        try #require(HotKeys.bindings.firstIndex { $0.id == id })
    }

    /// The defaults with a single slot replaced.
    private static func settings(
        _ id: UInt32,
        key: String,
        modifiers: ShortcutSettings.Modifiers
    ) throws -> ShortcutSettings {
        var value = ShortcutSettings.defaults
        value.choices[try index(of: id)] = .init(key: key, modifiers: modifiers)
        return value
    }

    private static func custom() throws -> ShortcutSettings {
        try settings(9, key: "J", modifiers: .controlOptionCommand)
    }

    // MARK: Validation

    @Test func defaultsMatchRegistry() throws {
        let defaults = ShortcutSettings.defaults
        #expect(defaults.choices.count == 16)
        #expect(ShortcutSettings.actions.count == 16)
        #expect(try defaults.bindings() == HotKeys.bindings)
    }

    // MARK: Rows

    @Test func everyAlternateSitsDirectlyBelowItsShortcut() throws {
        let ids = HotKeys.bindings.map(\.id)
        let order = ShortcutSettings.rowOrder
        // Every shortcut has exactly one row, and the saved order is the registry's own.
        #expect(order.sorted() == Array(ids.indices))
        #expect(ShortcutSettings.defaults.choices.count == order.count)
        #expect(order.map { ids[$0] } == [1, 2, 9, 3, 4, 5, 6, 7, 8, 13, 10, 11, 12, 14, 15, 16])

        for (alternate, primary) in ShortcutSettings.alternates {
            let row = try #require(order.firstIndex(of: try Self.index(of: alternate)))
            #expect(order[row - 1] == (try Self.index(of: primary)))
            // The texts say the same as the table.
            let name = ShortcutSettings.actions[try Self.index(of: primary)]
            #expect(ShortcutSettings.actions[try Self.index(of: alternate)] == name + " (alternativ)")
        }
        let marked = ids.filter { ShortcutSettings.actions[ids.firstIndex(of: $0)!].hasSuffix("(alternativ)") }
        #expect(Set(marked) == Set(ShortcutSettings.alternates.keys))
    }

    @Test func rowsSurviveAnUnknownRegistry() {
        // Without the shortcut it repeats, an alternate keeps its own place.
        #expect(ShortcutSettings.rowOrder(of: [1, 9, 3]) == [0, 1, 2])
        #expect(ShortcutSettings.rowOrder(of: [13, 9, 8, 2]) == [2, 0, 3, 1])
        #expect(ShortcutSettings.rowOrder(of: []) == [])
    }

    @Test func noDefaultChangedAndHyperIsExplained() {
        let hyper = HotKeys.bindings.filter { $0.modifiers == HotKeys.hyper }
        #expect(hyper.count == 15)
        #expect(HotKeys.bindings.map(\.name) == [
            "Hyper + D", "Hyper + K", "Hyper + 1", "Hyper + 2", "Hyper + 3", "Hyper + Z", "Hyper + W", "Hyper + E",
            "Control + Command + K", "Hyper + 4", "Hyper + 6", "Hyper + P", "Hyper + F", "Hyper + G", "Hyper + B",
            "Hyper + Tab"
        ])
        let text = ShortcutSettings.hyperExplanation
        for word in ["Hyper", "Control", "Option", "Shift", "Command", "⌃⌥⇧⌘", "samtidigt"] {
            #expect(text.contains(word))
        }
        #expect(!text.contains("\n"))
    }

    @Test func noTextClaimsToSeeAKeyThatAnotherAppHolds() {
        // Registration reports no error then, so a refusal is not blamed on another app either.
        let refused = ShortcutSettings.refusedNote(.init(key: "J", modifiers: .controlOptionCommand))
        #expect(refused == "Det sparade kortkommandot Control + Option + Command + J kunde inte aktiveras. "
            + "macOS tog inte emot det. Välj ett annat kortkommando.")
        let one = Problem.unavailable(names: ["Hyper + J"], restored: true).localizedDescription
        let two = Problem.unavailable(names: ["Hyper + J", "Hyper + L"], restored: false).localizedDescription
        #expect(one == "Kunde inte aktivera Hyper + J. macOS tog inte emot kortkommandot. De tidigare kortkommandona gäller igen.")
        #expect(two == "Kunde inte aktivera Hyper + J, Hyper + L. macOS tog inte emot kortkommandona. "
            + "Alla tidigare kortkommandon kunde inte återställas.")
        for text in [refused, one, two] {
            #expect(!text.contains("annan app") && !text.contains("upptaget"))
        }
        #expect(ShortcutSettings.undetectedNote.contains("får inget besked"))
    }

    @Test func slotSixteenIsHyperTab() throws {
        let index = try Self.index(of: 16)
        let choice = ShortcutSettings.defaults.choices[index]
        let binding = try ShortcutSettings.defaults.bindings()[index]
        #expect(choice == .init(key: "Tab", modifiers: .hyper))
        #expect(binding.name == "Hyper + Tab")
        #expect(binding.keyCode == UInt32(kVK_Tab))
        #expect(binding.modifiers == HotKeys.hyper)
        #expect(ShortcutSettings.keys.contains("Tab"))
    }

    @Test func overrideChangesBindingAndGuide() throws {
        let index = try Self.index(of: 9)
        let bindings = try Self.custom().bindings()
        let binding = bindings[index]
        #expect(binding.id == 9)
        #expect(binding.name == Self.customName)
        #expect(binding.keyCode == UInt32(kVK_ANSI_J))
        #expect(binding.modifiers == UInt32(controlKey | optionKey | cmdKey))

        // Every other slot keeps its registry value.
        var restored = bindings
        restored[index] = HotKeys.bindings[index]
        #expect(restored == HotKeys.bindings)

        let guide = ShortcutGuide(failures: [], bindings: bindings)
        let dial = try #require(guide.dial)
        #expect(dial != ShortcutGuide(failures: []).dial)
        #expect(dial.hasSuffix("J"))
        #expect(dial.count < binding.name.count)
        #expect(guide.dialSuffix.contains(dial))

        let failed = ShortcutGuide(failures: [9], bindings: bindings)
        #expect(failed.unavailable == [Self.customName])
        #expect(failed.dial != dial)
    }

    @Test func hyperVIsReserved() throws {
        let value = try Self.settings(9, key: "V", modifiers: .hyper)
        let action = ShortcutSettings.actions[try Self.index(of: 9)]
        #expect(throws: Problem.reserved(action: action)) {
            _ = try value.bindings()
        }
    }

    @Test func commandTabCannotBeExpressed() throws {
        #expect(ShortcutSettings.Modifiers(rawValue: "command") == nil)
        let index = try Self.index(of: 16)
        let switcher = [UInt32(cmdKey), UInt32(cmdKey | shiftKey)]
        for modifiers in ShortcutSettings.Modifiers.allCases {
            let value = try Self.settings(16, key: "Tab", modifiers: modifiers)
            let binding = try value.bindings()[index]
            #expect(binding.keyCode == UInt32(kVK_Tab))
            #expect(!switcher.contains(binding.modifiers))
        }
    }

    @Test(arguments: ["", "j", "Å", "F1", "AB"])
    func unknownKeyFails(key: String) throws {
        let value = try Self.settings(9, key: key, modifiers: .hyper)
        let action = ShortcutSettings.actions[try Self.index(of: 9)]
        #expect(throws: Problem.unknownKey(action: action, key: key)) {
            _ = try value.bindings()
        }
    }

    @Test func duplicateFails() {
        var value = ShortcutSettings.defaults
        let last = value.choices.count - 1
        value.choices[last] = value.choices[0]
        let expected = Problem.conflict(
            name: HotKeys.bindings[0].name,
            first: ShortcutSettings.actions[0],
            second: ShortcutSettings.actions[last]
        )
        #expect(throws: expected) { _ = try value.bindings() }
    }

    @Test func wrongLengthFails() {
        let choices = ShortcutSettings.defaults.choices
        let malformed = [[], Array(choices.dropLast()), choices + [choices[0]]]
        for candidate in malformed {
            let expected = Problem.wrongCount(expected: 16, actual: candidate.count)
            #expect(throws: expected) {
                _ = try ShortcutSettings(choices: candidate).bindings()
            }
        }
    }

    // MARK: Applying

    @Test func successRegistersThenPersistsThenReports() throws {
        let next = try Self.custom()
        let bindings = try next.bindings()
        let fake = FakeRegistry()
        try fake.apply(next)
        #expect(fake.events == [.register(bindings), .persist, .report([])])
        #expect(fake.installed == bindings)
    }

    @Test func validationPrecedesEffects() throws {
        let invalid = try Self.settings(9, key: "V", modifiers: .hyper)
        let fake = FakeRegistry()
        #expect(throws: Problem.self) { try fake.apply(invalid) }
        #expect(fake.events.isEmpty)
        #expect(fake.installed == HotKeys.bindings)
    }

    @Test func conflictRestoresWholeSet() throws {
        let next = try Self.custom()
        let bindings = try next.bindings()
        let action = ShortcutSettings.actions[try Self.index(of: 9)]
        let fake = FakeRegistry(occupied: [Self.customName])
        let expected = Problem.unavailable(
            names: ["\(Self.customName) (\(action))"],
            restored: true
        )
        #expect(throws: expected) { try fake.apply(next) }
        #expect(fake.events == [
            .register(bindings), .register(HotKeys.bindings), .report([])
        ])
        #expect(fake.installed == HotKeys.bindings)
    }

    @Test func persistenceFailureRestoresWholeSet() throws {
        let next = try Self.custom()
        let bindings = try next.bindings()
        let fake = FakeRegistry(persistFails: true)
        #expect(throws: FakeRegistry.DiskError.self) { try fake.apply(next) }
        #expect(fake.events == [
            .register(bindings), .persist,
            .register(HotKeys.bindings), .report([])
        ])
        #expect(fake.installed == HotKeys.bindings)
    }

    @Test func knownUnchangedFailureIsTolerated() throws {
        let next = try Self.custom()
        let bindings = try next.bindings()
        let taken = HotKeys.bindings[try Self.index(of: 8)].name
        let fake = FakeRegistry(occupied: [taken])
        try fake.apply(next, previousFailures: [8])
        #expect(fake.events == [.register(bindings), .persist, .report([8])])
        #expect(fake.installed == bindings)
    }

    @Test func knownFailureOnChangedChordStillBlocks() throws {
        let next = try Self.custom()
        let bindings = try next.bindings()
        let old = HotKeys.bindings[try Self.index(of: 9)].name
        let fake = FakeRegistry(occupied: [old, Self.customName])
        #expect(throws: Problem.self) {
            try fake.apply(next, previousFailures: [9])
        }
        #expect(fake.events == [
            .register(bindings), .register(HotKeys.bindings), .report([9])
        ])
        #expect(fake.installed == HotKeys.bindings)
    }
}

/// In-memory stand-in that derives failures from occupied chord names.
@MainActor
private final class FakeRegistry {
    nonisolated enum Event: Equatable {
        case register([HotKeys.Binding])
        case persist
        case report([UInt32])
    }

    nonisolated struct DiskError: Error {}

    private let occupied: Set<String>
    private let persistFails: Bool
    private(set) var events: [Event] = []
    private(set) var installed = HotKeys.bindings

    init(occupied: Set<String> = [], persistFails: Bool = false) {
        self.occupied = occupied
        self.persistFails = persistFails
    }

    func apply(
        _ proposed: ShortcutSettings,
        previousFailures: [UInt32] = []
    ) throws {
        try ShortcutSettings.apply(
            proposed,
            replacing: .defaults,
            previousFailures: previousFailures,
            register: { bindings in
                self.events.append(.register(bindings))
                self.installed = bindings
                return bindings
                    .filter { self.occupied.contains($0.name) }
                    .map { $0.id }
            },
            persist: {
                self.events.append(.persist)
                if self.persistFails { throw DiskError() }
            },
            report: { self.events.append(.report($0)) }
        )
    }
}
