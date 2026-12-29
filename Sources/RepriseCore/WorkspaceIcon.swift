import Foundation

/// The icon that stands for a workspace: the user's own choice, else one that suits the name, else the stored symbol.
/// Icons are never identifiers. Two workspaces may share one.
public enum WorkspaceIcon {
    public struct Choice: Equatable, Sendable, Identifiable {
        /// The name of a system symbol in macOS 14.
        public let symbol: String
        /// For tooltips and VoiceOver.
        public let name: String
        public var id: String { symbol }
    }

    public static let choices: [Choice] = [
        ("bubble.left.and.bubble.right.fill", "Pratbubblor"), ("envelope.fill", "Brev"), ("phone.fill", "Telefon"),
        ("person.2.fill", "Personer"), ("person.crop.circle.fill", "Person"), ("megaphone.fill", "Megafon"),
        ("chevron.left.forwardslash.chevron.right", "Kod"), ("terminal.fill", "Terminal"),
        ("server.rack", "Server"), ("network", "Nätverk"), ("cloud.fill", "Moln"), ("sparkles", "Stjärnglitter"),
        ("pencil", "Penna"), ("doc.text.fill", "Dokument"), ("note.text", "Anteckning"), ("book.fill", "Uppslagen bok"),
        ("books.vertical.fill", "Böcker"), ("newspaper.fill", "Tidning"), ("magnifyingglass", "Förstoringsglas"),
        ("graduationcap.fill", "Studentmössa"), ("chart.bar.fill", "Stapeldiagram"),
        ("chart.line.uptrend.xyaxis", "Kurva"), ("tablecells.fill", "Tabell"), ("paintpalette.fill", "Palett"),
        ("paintbrush.fill", "Pensel"), ("camera.fill", "Kamera"), ("photo.fill", "Bild"), ("video.fill", "Videokamera"),
        ("film.fill", "Film"), ("music.note", "Not"), ("mic.fill", "Mikrofon"), ("headphones", "Hörlurar"),
        ("gamecontroller.fill", "Handkontroll"), ("banknote.fill", "Sedel"), ("creditcard.fill", "Betalkort"),
        ("cart.fill", "Kundvagn"), ("building.columns.fill", "Pelarbyggnad"), ("building.2.fill", "Kontorshus"),
        ("house.fill", "Hus"), ("figure.run", "Löpare"), ("heart.fill", "Hjärta"), ("cross.case.fill", "Läkarväska"),
        ("fork.knife", "Bestick"), ("cup.and.saucer.fill", "Kopp"), ("airplane", "Flygplan"), ("car.fill", "Bil"),
        ("map.fill", "Karta"), ("calendar", "Kalender"), ("checklist", "Checklista"), ("clock.fill", "Klocka"),
        ("gearshape.fill", "Kugghjul"), ("lock.fill", "Lås"), ("folder.fill", "Mapp"), ("archivebox.fill", "Arkivlåda"),
        ("briefcase.fill", "Portfölj"), ("hammer.fill", "Hammare"), ("lightbulb.fill", "Glödlampa"),
        ("star.fill", "Stjärna"), ("flag.fill", "Flagga"), ("leaf.fill", "Löv")
    ].map { Choice(symbol: $0.0, name: $0.1) }

    private static let known = Dictionary(uniqueKeysWithValues: choices.map { ($0.symbol, $0) })

    public static func choice(_ symbol: String?) -> Choice? { symbol.flatMap { known[$0] } }

    /// `stored` is the workspace's own symbol, for names that say nothing.
    public static func symbol(for name: String, chosen: String?, stored: String) -> String {
        choice(chosen)?.symbol ?? automatic(for: name) ?? stored
    }

    // MARK: From the name

    private struct Rule {
        let symbol: String
        /// Folded words. A star allows a word that is too short for it to begin or end a compound.
        let words: [String]
        /// Words that say little lose against all others.
        var general = false
    }

    /// The least length of a word that can also be the beginning or end of a longer one.
    private static let safe = 5

    private static let rules: [Rule] = [
        Rule(symbol: "bubble.left.and.bubble.right.fill",
             words: words("kommunikation kommunicera communication chat chatt chattar meddelanden messages messaging slack teams "
                + "dialog samtal prata sms social socialt sociala")),
        Rule(symbol: "person.2.fill",
             words: words("mote* moten *mote *moten meeting meetings kund kunder customer customers client clients "
                + "personal medarbetare team grupp")),
        Rule(symbol: "envelope.fill", words: words("mail mejl mail* mejl* epost post email inkorg inbox brev")),
        Rule(symbol: "megaphone.fill", words: words("marknad marknadsforing marketing kampanj kampanjer reklam pr")),
        Rule(symbol: "chevron.left.forwardslash.chevron.right",
             words: words("kod koda kodning kod* code coding utveckling development dev programmering programming "
                + "webbutveckling developer utvecklare software mjukvara app appar github")),
        Rule(symbol: "server.rack",
             words: words("server servrar servers drift devops homelab infrastruktur infrastructure hosting")),
        Rule(symbol: "network", words: words("natverk network networking nat unifi")),
        Rule(symbol: "sparkles", words: words("ai ki llm claude chatgpt gemini agenter agents maskininlarning")),
        Rule(symbol: "pencil",
             words: words("skriva skriv skrivande writing write text texter artikel artiklar blogg blog manus")),
        Rule(symbol: "note.text",
             words: words("anteckningar anteckning notes note journal dagbok diary memo minnen")),
        Rule(symbol: "chart.bar.fill",
             words: words("analys analyser analysis analytics statistik statistics data rapport rapporter report "
                + "reports reporting nyckeltal kpi dashboard uppfoljning")),
        Rule(symbol: "paintpalette.fill",
             words: words("studio kreativt kreativ kreativitet creative design grafik graphics konst art "
                + "illustration teckna")),
        Rule(symbol: "camera.fill",
             words: words("foto foto* *foto foton fotografi fotografering photo photos photo* photography lightroom "
                + "bild bilder bild*")),
        Rule(symbol: "video.fill",
             words: words("video videor film filmer film* filmning youtube stream streaming")),
        Rule(symbol: "music.note", words: words("musik music lat latar songs spotify gitarr piano")),
        Rule(symbol: "mic.fill", words: words("podd poddar podd* podcast podcasts ljud audio inspelning")),
        Rule(symbol: "banknote.fill",
             words: words("ekonomi economy finance finances finans budget budgetering bokforing accounting faktura "
                + "fakturor invoices bank skatt moms pengar money lon")),
        Rule(symbol: "building.columns.fill",
             words: words("politik politics politiskt parti kommun kommunen kommunfullmaktige fullmaktige namnd "
                + "region regionen myndighet government juridik legal")),
        Rule(symbol: "house.fill",
             words: words("hem hemma hemmet home familj familjen family hus huset house privat private personligt "
                + "personal barn barnen")),
        Rule(symbol: "figure.run",
             words: words("traning trana training workout workouts gym fitness sport idrott lopning running")),
        Rule(symbol: "heart.fill", words: words("halsa health valmaende wellness vard")),
        Rule(symbol: "calendar",
             words: words("planering planera planning plan planer kalender calendar schema schedule vecka veckan week")),
        Rule(symbol: "checklist", words: words("uppgifter tasks todo attgora checklista")),
        Rule(symbol: "magnifyingglass", words: words("research forskning undersokning utredning sokning")),
        Rule(symbol: "book.fill", words: words("lasa lasning reading bok bocker books bibliotek library")),
        Rule(symbol: "graduationcap.fill",
             words: words("studier studera plugg plugga skola skolan school learning larande utbildning education kurs "
                + "kurser course courses universitet university")),
        Rule(symbol: "airplane", words: words("resa resor travel trip trips semester vacation holiday resplanering")),
        Rule(symbol: "cart.fill",
             words: words("shopping handla inkop kopa butik shop shoppa e-handel ehandel webbshop")),
        Rule(symbol: "gamecontroller.fill", words: words("spel spela games game gaming *spel steam")),
        Rule(symbol: "fork.knife",
             words: words("mat matlagning food recept recipes cooking restaurang middag lunch")),
        Rule(symbol: "newspaper.fill", words: words("nyheter news tidning tidningar press")),
        Rule(symbol: "gearshape.fill",
             words: words("admin administration installningar settings system verktyg tools"), general: true),
        Rule(symbol: "video.fill", words: words("redigering editing"), general: true),
        Rule(symbol: "archivebox.fill", words: words("arkiv archive gammalt old"), general: true),
        Rule(symbol: "briefcase.fill",
             words: words("jobb jobbet arbete work kontor office foretag foretaget company business"), general: true),
        Rule(symbol: "folder.fill", words: words("projekt project projects"), general: true)
    ]

    private static func words(_ text: String) -> [String] { text.split(separator: " ").map(String.init) }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Nil when the name says nothing. The most specific match wins: a telling word before a general one, a whole
    /// word before a part of one, then the longest, then the first in the name.
    public static func automatic(for name: String) -> String? {
        let tokens = fold(name).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var best: (rank: [Int], symbol: String)?
        for rule in rules {
            for entry in rule.words {
                let word = entry.filter { $0 != "*" }
                for (position, token) in tokens.enumerated() {
                    let whole = token == word
                    let starts = (word.count >= safe || entry.hasSuffix("*")) && token.hasPrefix(word)
                    let ends = (word.count >= safe || entry.hasPrefix("*")) && token.hasSuffix(word)
                    guard whole || starts || ends else { continue }
                    let rank = [rule.general ? 0 : 1, whole ? 1 : 0, word.count, -position]
                    if best.map({ $0.rank.lexicographicallyPrecedes(rank) }) ?? true { best = (rank, rule.symbol) }
                }
            }
        }
        return best?.symbol
    }

    #if DEBUG
    static var automaticSymbols: [String] { rules.map(\.symbol) }
    #endif
}

public extension ProjectBook.Project {
    /// What to show everywhere for this workspace.
    var icon: String { WorkspaceIcon.symbol(for: name, chosen: options.icon, stored: symbol) }
}
