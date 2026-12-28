import AppKit
import RepriseMac

/// macOS has no request for access to another app's folder. It asks by itself at the first real access,
/// so that access must follow an explanation and a choice the user just made.
@MainActor
final class EdgeFolderAccess {
    static let key = "edgeFolderAccessExplained"

    private let defaults: UserDefaults?
    private var noticed = false
    private(set) var needsExplanation: Bool
    /// The latest access was refused by macOS. Cleared by the next access that succeeds.
    private(set) var blocked = false

    /// Without `defaults` the explanation counts as given and nothing is stored.
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        needsExplanation = defaults.map { !$0.bool(forKey: Self.key) } ?? false
    }

    func explained() {
        needsExplanation = false
        defaults?.set(true, forKey: Self.key)
    }

    /// True once per launch.
    func shouldNotice() -> Bool {
        defer { noticed = true }
        return !noticed
    }

    /// Returns whether macOS refused. Other errors say nothing about the permission.
    @discardableResult
    func record(_ error: (any Error)?) -> Bool {
        guard let error else { blocked = false; return false }
        guard error as? ProfileLauncher.Failure == .blocked || error as? ProfilePicker.Failure == .blocked
        else { return false }
        blocked = true
        return true
    }
}

extension AppDelegate {
    static let edgeFolderExplanation = "macOS kan nu fråga om Reprise får åtkomst till data från andra appar. Reprise läser bara namnen på Edges profilmappar, inte vad de innehåller."
    static let edgeFolderBlocked = "Reprise kan därför inte se vilka profiler som finns eller öppna dem. Tillåt Reprise under Filer och mappar i Integritet och säkerhet och försök igen. Reprise behöver inte Full skivtillgång."
    static let edgeFolderUnasked = "Edge-profilen öppnades inte, eftersom macOS först behöver fråga dig. Välj Öppna nytt Edge-fönster en gång."

    /// Explains once before the first access. Returns false if the user cancels, and then nothing is read.
    func prepareEdgeFolder() -> Bool {
        let access = profileController.access
        guard access.needsExplanation else { return true }
        guard prompt("Läsa Edges profilmappar?", message: Self.edgeFolderExplanation,
                     button: "Fortsätt", cancel: true) != nil else { return false }
        access.explained()
        return true
    }

    func explainEdgeFolderBlocked() {
        guard prompt("macOS hindrar Reprise från att läsa Edges mapp", message: Self.edgeFolderBlocked,
                     button: "Öppna inställningar", cancel: true) != nil else { return }
        PrivacySettings.files.open()
    }

    /// Runs an access the user just asked for. Returns nil if macOS refused, which is then already explained.
    func readingEdgeFolder<T>(_ body: () throws -> T) throws -> T? {
        guard prepareEdgeFolder() else { return nil }
        do {
            let value = try body()
            profileController.access.record(nil)
            return value
        } catch {
            guard profileController.access.record(error) else { throw error }
            explainEdgeFolderBlocked()
            return nil
        }
    }
}
