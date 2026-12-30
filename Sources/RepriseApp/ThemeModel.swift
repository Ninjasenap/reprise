import Foundation

/// An opaque 24-bit sRGB color with a single canonical text form.
struct ThemeColor: Hashable, Sendable {
    static let black = ThemeColor(0x000000)
    static let white = ThemeColor(0xFFFFFF)

    let rgb: UInt32

    init(_ rgb: UInt32) { self.rgb = rgb & 0xFFFFFF }

    init(red: Double, green: Double, blue: Double) {
        func byte(_ value: Double) -> UInt32 {
            value.isFinite ? UInt32((min(max(value, 0), 1) * 255).rounded()) : 0
        }
        self.init(byte(red) << 16 | byte(green) << 8 | byte(blue))
    }

    /// Accepts only the exact uppercase form written by `hex`.
    init?(hex: String) {
        guard hex.utf8.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(value)
        guard self.hex == hex else { return nil }
    }

    var hex: String {
        let digits = String(rgb, radix: 16, uppercase: true)
        return String(repeating: "0", count: 6 - digits.count) + digits
    }

    var red: Double { Double(rgb >> 16 & 0xFF) / 255 }
    var green: Double { Double(rgb >> 8 & 0xFF) / 255 }
    var blue: Double { Double(rgb & 0xFF) / 255 }

    /// WCAG relative luminance.
    var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func contrast(with other: ThemeColor) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func mixed(with other: ThemeColor, by amount: Double) -> ThemeColor {
        ThemeColor(red: red + (other.red - red) * amount,
                   green: green + (other.green - green) * amount,
                   blue: blue + (other.blue - blue) * amount)
    }

    /// Spread the channels around middle gray.
    func stretched(by factor: Double) -> ThemeColor {
        ThemeColor(red: (red - 0.5) * factor + 0.5,
                   green: (green - 0.5) * factor + 0.5,
                   blue: (blue - 0.5) * factor + 0.5)
    }
}

/// Raw values define the stored color order.
enum ThemeRole: Int, CaseIterable, Identifiable, Sendable {
    case background, panel, text, secondary, outline, active, candidate

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .background: "Bakgrund"
        case .panel: "Sektorer"
        case .text: "Text"
        case .secondary: "Dämpad text"
        case .outline: "Konturer"
        case .active: "Aktiv arbetsyta"
        case .candidate: "Markerat val"
        }
    }
}

struct ThemeColors: Equatable, Sendable {
    private var values: [ThemeColor]

    init?(_ values: [ThemeColor]) {
        guard values.count == ThemeRole.allCases.count else { return nil }
        self.values = values
    }

    init?(stored: String) {
        let colors = stored.split(separator: " ", omittingEmptySubsequences: false)
            .compactMap { ThemeColor(hex: String($0)) }
        self.init(colors)
        // Also rejects malformed fields dropped above.
        guard self.stored == stored else { return nil }
    }

    var stored: String { values.map(\.hex).joined(separator: " ") }

    subscript(role: ThemeRole) -> ThemeColor {
        get { values[role.rawValue] }
        set { values[role.rawValue] = newValue }
    }
}

enum ThemeIssue: Equatable, Sendable {
    case name, duplicateName
    case textContrast, secondaryContrast, outlineContrast
    case activeSurface, candidateSurface, activeCandidate

    var message: String {
        switch self {
        case .name: "Ange ett namn med 1 till \(DialTheme.maximumNameLength) tecken på en rad."
        case .duplicateName: "Namnet används redan av ett annat tema."
        case .textContrast: "Texten behöver minst 4,5:1 i kontrast mot bakgrund och sektorer."
        case .secondaryContrast: "Den dämpade texten behöver minst 4,5:1 mot bakgrund och sektorer."
        case .outlineContrast: "Konturerna behöver minst 3:1 mot bakgrunden."
        case .activeSurface: "Aktiv arbetsyta behöver skilja sig tydligare i ljushet från sektorerna."
        case .candidateSurface: "Markerat val behöver skilja sig tydligare i ljushet från sektorerna."
        case .activeCandidate: "Aktiv arbetsyta och markerat val behöver skilja sig tydligare i ljushet."
        }
    }
}

struct DialTheme: Identifiable, Equatable, Sendable {
    static let maximumNameLength = 40

    let id: String
    var name: String
    var colors: ThemeColors

    var isPreset: Bool { Self.presets.contains { $0.id == id } }

    /// A new, unsaved theme based on this one.
    func copy() -> DialTheme {
        DialTheme(id: UUID().uuidString, name: String("\(name) kopia".suffix(Self.maximumNameLength)), colors: colors)
    }

    var trimmed: DialTheme {
        var result = self
        result.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return result
    }

    /// Labels on the active and candidate fills choose their own readable ink.
    /// See `DialPalette.ink`, which always reaches 4.5:1 on a solid color.
    var issues: [ThemeIssue] {
        var result: [ThemeIssue] = []
        let forbidden: Set<Unicode.GeneralCategory> = [.control, .format, .lineSeparator, .paragraphSeparator]
        if name.isEmpty || name != trimmed.name || name.count > Self.maximumNameLength || name.utf8.count > 400
            || name.unicodeScalars.contains(where: { forbidden.contains($0.properties.generalCategory) }) {
            result.append(.name)
        }
        func lowest(_ role: ThemeRole) -> Double {
            min(colors[role].contrast(with: colors[.background]), colors[role].contrast(with: colors[.panel]))
        }
        if lowest(.text) < 4.5 { result.append(.textContrast) }
        if lowest(.secondary) < 4.5 { result.append(.secondaryContrast) }
        if colors[.outline].contrast(with: colors[.background]) < 3 { result.append(.outlineContrast) }
        if colors[.active].contrast(with: colors[.panel]) < 1.5 { result.append(.activeSurface) }
        if colors[.candidate].contrast(with: colors[.panel]) < 1.5 { result.append(.candidateSurface) }
        if colors[.active].contrast(with: colors[.candidate]) < 1.5 { result.append(.activeCandidate) }
        return result
    }
}

extension DialTheme {
    private static func preset(_ id: String, _ name: String, _ colors: UInt32...) -> DialTheme {
        // Presets are compile-time constants covered by tests.
        DialTheme(id: id, name: name, colors: ThemeColors(colors.map { ThemeColor($0) })!)
    }

    // Order: background, panel, text, secondary, outline, active, candidate.
    // Every preset pairs a blue active project with a warm candidate.
    static let reprise = preset("reprise", "Reprise",
                                0x181A20, 0x2A2E37, 0xF5F5F5, 0xC9C9C9, 0x6B6B6B, 0x1257CF, 0xFFD19C)

    static let presets: [DialTheme] = [
        reprise,
        preset("forest", "Forest", 0x14201A, 0x20332A, 0xEEF5EE, 0xB9CBBD, 0x6F8F7C, 0x2F6FA8, 0xF2C078),
        preset("darcula", "Darcula", 0x2B2B2B, 0x3C3F41, 0xD5DCE4, 0xA9B7C6, 0x8A8F94, 0x3574B8, 0xFFC66D),
        preset("macos-dark", "macOS Dark", 0x1E1E1E, 0x2D2D2F, 0xF5F5F7, 0xC7C7CC, 0x7C7C80, 0x0A66D6, 0xFFB340),
        preset("macos-light", "macOS Light", 0xF5F5F7, 0xE5E5EA, 0x1D1D1F, 0x515154, 0x7A7A80, 0x0066CC, 0xF5A030),
        preset("nord", "Nord", 0x2E3440, 0x3B4252, 0xECEFF4, 0xD8DEE9, 0x7B88A1, 0x5E81AC, 0xEBCB8B),
        preset("dracula", "Dracula", 0x282A36, 0x44475A, 0xF8F8F2, 0xD6D8E6, 0x8A94BE, 0x6272A4, 0xFFB86C),
        preset("solarized-light", "Solarized Light",
               0xFDF6E3, 0xEEE8D5, 0x073642, 0x4F646B, 0x657B83, 0x268BD2, 0xE0A526),
        preset("solarized-dark", "Solarized Dark",
               0x002B36, 0x073642, 0xEEE8D5, 0xA9B5B5, 0x657B83, 0x268BD2, 0xE0A526),
        preset("gruvbox", "Gruvbox", 0x282828, 0x3C3836, 0xEBDBB2, 0xD5C4A1, 0x928374, 0x458588, 0xFABD2F),
        preset("tokyo-night", "Tokyo Night", 0x1A1B26, 0x292E42, 0xC0CAF5, 0xA9B1D6, 0x6B75A0, 0x3D59A1, 0xE0AF68),
    ]
}

/// The complete persisted value. Presets are never stored, only referenced by ID.
struct ThemeState: Equatable, Sendable {
    static let maximumThemes = 50
    static let initial = ThemeState(custom: [], selected: DialTheme.reprise.id)

    var custom: [DialTheme]
    var selected: String

    var themes: [DialTheme] { DialTheme.presets + custom }
    var current: DialTheme { themes.first { $0.id == selected } ?? .reprise }

    func issues(for theme: DialTheme) -> [ThemeIssue] {
        let duplicate = themes.contains {
            $0.id != theme.id && $0.name.compare(theme.name, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
        }
        return theme.issues + (duplicate ? [.duplicateName] : [])
    }

    var isValid: Bool {
        custom.count <= Self.maximumThemes
            && Set(themes.map(\.id)).count == themes.count
            && custom.allSatisfy { UUID(uuidString: $0.id)?.uuidString == $0.id && issues(for: $0).isEmpty }
            && themes.contains { $0.id == selected }
    }
}

enum ThemeFailure: LocalizedError, Equatable {
    case unavailable, unsafeStorage, conflict, invalid, limit

    var errorDescription: String? {
        switch self {
        case .unavailable: "Teman kan bara sparas i den installerade appen."
        case .unsafeStorage: "Temafilen kunde inte läsas eller sparas säkert. Den har lämnats orörd."
        case .conflict: "Temana har ändrats på annat håll. Läs in igen och försök på nytt."
        case .invalid: "Temat är ogiltigt och har inte sparats."
        case .limit: "Du kan spara högst \(ThemeState.maximumThemes) egna teman."
        }
    }
}
