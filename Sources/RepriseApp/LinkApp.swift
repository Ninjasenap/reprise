import Foundation
import RepriseCore

/// Which apps can have a saved link. The same apps are opened when the user switches to a linked workspace.
enum LinkPolicy {
    static let browser = "com.microsoft.edgemac"

    /// Also covers preview versions and web apps, which have identifiers of their own and are never saved.
    static func isEdge(_ bundleID: String) -> Bool { bundleID.lowercased().hasPrefix(browser) }

    /// Edge itself. A saved link names the app, never the profile that a window uses.
    static func isBrowser(_ bundleID: String) -> Bool { bundleID.lowercased() == browser }

    static func isApple(_ bundleID: String) -> Bool { bundleID.lowercased().hasPrefix("com.apple.") }

    static func allows(_ bundleID: String) -> Bool {
        ResumePolicy.isWellFormed(bundleID) && (!isEdge(bundleID) || isBrowser(bundleID))
            && bundleID.lowercased() != Bundle.main.bundleIdentifier?.lowercased()
    }

    /// Any depth inside the three application folders, but never an app nested in another bundle.
    static func isStandardLocation(_ url: URL) -> Bool {
        isStandardLocation(url, home: FileManager.default.homeDirectoryForCurrentUser.path)
    }

    static func isStandardLocation(_ url: URL, home: String) -> Bool {
        guard url.isFileURL, let parts = LocalPath.components(url.path), let user = LocalPath.components(home)
        else { return false }
        return [["Applications"], ["System", "Applications"], user + ["Applications"]].contains { folder in
            guard parts.starts(with: folder), let name = parts.last, parts.count > folder.count else { return false }
            let between = parts[folder.count..<(parts.count - 1)]
            return name.hasSuffix(".app") && name != ".app"
                && between.allSatisfy { !$0.lowercased().hasSuffix(".app") }
        }
    }
}

/// The verified identity behind a saved link. No path, name, window title or argument is ever stored.
struct LinkApp: Equatable, Sendable {
    let bundleID: String
    /// Empty only for Apple's own apps, which carry no team identifier.
    let team: String
    let requirement: String

    init?(bundleID: String, team: String, requirement: String) {
        guard Self.allows(bundleID), Self.acceptsIdentity(team: team, requirement: requirement)
                || (team.isEmpty && LinkPolicy.isApple(bundleID) && Self.acceptsRequirement(requirement))
        else { return nil }
        self.bundleID = bundleID
        self.team = team
        self.requirement = requirement
    }

    static func allows(_ bundleID: String) -> Bool { LinkPolicy.allows(bundleID) }
    static func isStandardLocation(_ url: URL) -> Bool { LinkPolicy.isStandardLocation(url) }
    /// Who may have signed the app. Compiled together with the identifier.
    static func signer(_ bundleID: String) -> String {
        LinkPolicy.isApple(bundleID) ? "(anchor apple or (\(distributed)))" : distributed
    }

    /// Mac App Store or Developer ID. Ad hoc and locally signed apps never qualify.
    private static let distributed = """
        anchor apple generic and (
            certificate leaf[field.1.2.840.113635.100.6.1.9] or (
                certificate 1[field.1.2.840.113635.100.6.2.6]
                and certificate leaf[field.1.2.840.113635.100.6.1.13]
            )
        )
        """

    private static func acceptsIdentity(team: String, requirement: String) -> Bool {
        team.utf8.count == 10
            && team.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) }
            && acceptsRequirement(requirement)
    }

    private static func acceptsRequirement(_ requirement: String) -> Bool {
        (1...2_048).contains(requirement.utf8.count)
            && requirement.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }
}
