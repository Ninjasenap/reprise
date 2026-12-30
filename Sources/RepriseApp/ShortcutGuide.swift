/// Pure text model describing which shortcuts work after registration.
/// The active bindings are the single source of truth for identifiers, names and order.
struct ShortcutGuide: Sendable {
    /// Registry defaults by identifier, built once because guides are created in bulk.
    private static let defaults = Dictionary(
        HotKeys.bindings.map { ($0.id, $0) },
        uniquingKeysWith: { first, _ in first }
    )

    private let failed: Set<UInt32>
    private let bindings: [HotKeys.Binding]

    init(failures: [UInt32], bindings: [HotKeys.Binding] = HotKeys.bindings) {
        self.bindings = bindings
        failed = Set(failures)
    }

    private var dialKeys: [String] { [9, 2].compactMap(label) }
    private var searchKeys: [String] { [8, 13].compactMap(label) }
    var dial: String? { dialKeys.first }
    var search: String? { searchKeys.first }

    /// Full names in registry order. Unknown and duplicate failures vanish here.
    var unavailable: [String] {
        bindings.compactMap { failed.contains($0.id) ? $0.name : nil }
    }

    func suffix(_ id: UInt32) -> String { Self.menuSuffix(label(id)) }
    var dialSuffix: String { Self.menuSuffix(dial) }
    var searchSuffix: String { Self.menuSuffix(search) }

    func help(gesture: String) -> String {
        // Keep the menu routes usable even if no global key could be registered.
        func menu(_ title: String, _ keys: [String]) -> String {
            keys.isEmpty ? title : title + " · " + keys.joined(separator: " eller ")
        }
        let routes = [
            "Klicka på Reprise i menyraden",
            menu("Visa Krans", dialKeys),
            menu("Sök arbetsyta", searchKeys),
            "Tillbaka till föregående arbetsyta" + suffix(15),
            "Växla mellan fönster" + suffix(16),
            "Koppla eller lossa fönster" + suffix(7),
            "Fönster här → Fäst på alla arbetsytor" + suffix(12),
            "Placera fönster → Välj zon…" + suffix(14),
            "Ångra placering" + suffix(6)
        ]

        var controls = [
            "I Krans väljer du med pilarna. Retur byter direkt.",
            "Tryck R för att först granska resurser och layout.",
            "Välj zon med siffror eller piltangenter. Retur placerar fönstret."
        ]
        if let key = label(1) { controls.append("Håll \(key), peka och släpp för att byta.") }
        if let key = label(3) { controls.append("\(key)  Zon 2 vid tre kolumner, annars zon 1.") }
        let layouts: [(UInt32, String)] = [
            (4, "Halvor"), (5, "30/40/30"), (10, "Fyra kolumner"), (11, "Sex zoner")
        ]
        let active = layouts.compactMap { id, layout in label(id).map { "\($0)  \(layout)" } }
        for start in stride(from: 0, to: active.count, by: 2) {
            controls.append(active[start...].prefix(2).joined(separator: " · "))
        }
        if bindings.contains(where: { $0.modifiers == HotKeys.hyper && !failed.contains($0.id) }) {
            controls.append("Hyper = ⌃⌥⇧⌘ samtidigt.")
        }

        var sections = [
            routes.joined(separator: "\n"),
            controls.joined(separator: "\n"),
            """
            Skriv i ”Sök arbetsyta”
            Studio 26/37/37 · Bara den här gången
            Spara layout här 26/37/37 · Bara på den här skärmen
            Utelämna ”här” för arbetsytans standard.
            Spara mall 26/37/37 som Skrivrum · Använd senare
            """,
            [gesture, "Ändra gesten i Layout."].filter { !$0.isEmpty }.joined(separator: " "),
            // A window can belong to several workspaces, and links are saved for each app.
            """
            Vid byte visas fönster som är kopplade till arbetsytan och fönster som är fästa. \
            Fönster som bara hör till andra arbetsytor döljs. \
            När Koppla fönster automatiskt är på döljs också fönster som inte är kopplade. \
            Okopplade fönster i Finder och andra delar av macOS ligger kvar.
            Reprise sparar vilka arbetsytor en app hör till, och det finns kvar när Reprise startas om. \
            Appar som inte kan sparas är kopplade tills Reprise avslutas. Fästa fönster sparas inte.
            """
        ]
        let inactive = unavailable
        if !inactive.isEmpty { sections.append("Ej aktiva\n" + inactive.joined(separator: ", ")) }
        return sections.joined(separator: "\n\n")
    }

    private func label(_ id: UInt32) -> String? {
        guard !failed.contains(id),
              let binding = bindings.first(where: { $0.id == id })
        else { return nil }
        if binding.modifiers == HotKeys.hyper { return binding.name }
        // Other defaults keep their full names. The dial default is always compact.
        if id != 9, let original = Self.defaults[id],
           original.keyCode == binding.keyCode,
           original.modifiers == binding.modifiers {
            return binding.name
        }
        return Self.compact(binding.name)
    }

    /// Turns a full name such as "Control + Command + K" into "⌃⌘K".
    private static func compact(_ name: String) -> String {
        name.split(separator: " ").map { part -> String in
            switch part {
            case "+": ""
            case "Control": "⌃"
            case "Option": "⌥"
            case "Shift": "⇧"
            case "Command": "⌘"
            default: String(part)
            }
        }.joined()
    }

    private static func menuSuffix(_ label: String?) -> String {
        label.map { "    " + $0 } ?? ""
    }
}
