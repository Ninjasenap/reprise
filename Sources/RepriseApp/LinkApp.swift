import Foundation
import RepriseCore

/// An app identity that can be verified against its bundle and process. Each type brings its own policy,
/// so an app that may be linked is never accepted where an approval to open it is required.
protocol SignedApp: Equatable, Sendable {
    var bundleID: String { get }
    /// Empty only for Apple's own apps, which carry no team identifier.
    var team: String { get }
    var requirement: String { get }
    init?(workspace: UUID, bundleID: String, team: String, requirement: String)

    static func allows(_ bundleID: String) -> Bool
    static func isStandardLocation(_ url: URL) -> Bool
    /// Who may have signed the app. Compiled together with the identifier.
    static func signer(_ bundleID: String) -> String
    static var locationFailure: ResumeFailure { get }
    static var identityFailure: ResumeFailure { get }
}

extension SignedApp {
    /// Mac App Store or Developer ID. Ad hoc and locally signed apps never qualify.
    static var distributed: String {
        """
        anchor apple generic and (
            certificate leaf[field.1.2.840.113635.100.6.1.9] or (
                certificate 1[field.1.2.840.113635.100.6.2.6]
                and certificate leaf[field.1.2.840.113635.100.6.1.13]
            )
        )
        """
    }

    static func acceptsIdentity(team: String, requirement: String) -> Bool {
        team.utf8.count == 10
            && team.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) }
            && acceptsRequirement(requirement)
    }

    static func acceptsRequirement(_ requirement: String) -> Bool {
        (1...2_048).contains(requirement.utf8.count)
            && requirement.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
    }
}

/// Which apps can have a saved link. A saved link never opens an app, so this is wider than `ResumePolicy`.
enum LinkPolicy {
    /// One app rule cannot tell Edge profiles apart, so Edge and its web apps never have one.
    static func isEdge(_ bundleID: String) -> Bool {
        bundleID.lowercased().hasPrefix("com.microsoft.edgemac")
    }

    static func isApple(_ bundleID: String) -> Bool { bundleID.lowercased().hasPrefix("com.apple.") }

    static func allows(_ bundleID: String) -> Bool {
        ResumePolicy.isWellFormed(bundleID) && !isEdge(bundleID)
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
struct LinkApp: SignedApp {
    let workspace: UUID
    let bundleID: String
    let team: String
    let requirement: String

    init?(workspace: UUID, bundleID: String, team: String, requirement: String) {
        guard Self.allows(bundleID), Self.acceptsIdentity(team: team, requirement: requirement)
                || (team.isEmpty && LinkPolicy.isApple(bundleID) && Self.acceptsRequirement(requirement))
        else { return nil }
        self.workspace = workspace
        self.bundleID = bundleID
        self.team = team
        self.requirement = requirement
    }

    /// The same verified app identity for another workspace.
    func owned(by workspace: UUID) -> LinkApp? {
        LinkApp(workspace: workspace, bundleID: bundleID, team: team, requirement: requirement)
    }

    static func allows(_ bundleID: String) -> Bool { LinkPolicy.allows(bundleID) }
    static func isStandardLocation(_ url: URL) -> Bool { LinkPolicy.isStandardLocation(url) }
    static func signer(_ bundleID: String) -> String {
        LinkPolicy.isApple(bundleID) ? "(anchor apple or (\(distributed)))" : distributed
    }
    static var locationFailure: ResumeFailure { .linkLocation }
    static var identityFailure: ResumeFailure { .linkIdentity }
}
