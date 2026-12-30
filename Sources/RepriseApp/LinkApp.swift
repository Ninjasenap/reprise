import Foundation
import RepriseCore

/// Which apps can have a saved link. The same apps are opened when the user switches to a linked workspace.
enum LinkPolicy {
    static func isApple(_ bundleID: String) -> Bool { bundleID.lowercased().hasPrefix("com.apple.") }

    static func allows(_ bundleID: String) -> Bool {
        ResumePolicy.isWellFormed(bundleID) && bundleID.lowercased() != Bundle.main.bundleIdentifier?.lowercased()
    }

    static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }

    /// Where macOS keeps Safari. `/Applications/Safari.app` is a link to it. Read-only.
    static let cryptexApplications = "/System/Volumes/Preboot/Cryptexes/App/System/Applications"
    /// Finder lies here among about a hundred helpers, and a few more apps in its `Applications`. Read-only.
    static let coreServices = "/System/Library/CoreServices"
    static let finder = coreServices + "/Finder.app"
    static let finderID = "com.apple.finder"

    /// Finder runs in every session, and a request to open it makes a new window. Reprise therefore never opens it
    /// and never asks it for a window. A saved link only brings its windows back.
    static func opens(_ bundleID: String?) -> Bool { bundleID?.lowercased() != finderID }

    /// Any depth inside the application folders, but never an app nested in another bundle. In CoreServices, only
    /// Finder itself and an app directly in `Applications`, never one of the helpers beside Finder. The path is
    /// compared as it is written, so a link to one of the folders does not count. See `resolved`.
    static func isStandardLocation(_ url: URL) -> Bool { isStandardLocation(url, home: home) }

    static func isStandardLocation(_ url: URL, home: String) -> Bool {
        guard url.isFileURL, let parts = LocalPath.components(url.path), let user = LocalPath.components(home),
              let core = LocalPath.components(coreServices), let cryptex = LocalPath.components(cryptexApplications),
              let name = parts.last, name.hasSuffix(".app"), name != ".app" else { return false }
        let folder = Array(parts.dropLast())
        if folder == core { return parts == LocalPath.components(finder) }
        if folder == core + ["Applications"] { return true }
        return [["Applications"], ["System", "Applications"], user + ["Applications"], cryptex].contains { root in
            folder.starts(with: root) && folder.dropFirst(root.count).allSatisfy { !$0.lowercased().hasSuffix(".app") }
        }
    }

    /// The bundle to check and open, or nil if no link may be saved for an app at that path. The path must lie in
    /// one of the places above as it is written, so nothing outside them is read. Without a link in it, it is
    /// returned as it is. With a link, it counts only when it leads into the folder where macOS keeps Safari, as
    /// `/Applications/Safari.app` does, and the real path is then returned. That folder is read-only. A link to a
    /// place that the user can change is never followed.
    static func resolved(_ url: URL, home: String = home) -> URL? {
        guard isStandardLocation(url, home: home) else { return nil }
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        let linked = descriptor < 0 && errno == ELOOP
        if descriptor >= 0 { close(descriptor) }
        guard linked else { return url }
        guard let real = realpath(url.path, nil) else { return nil }
        defer { free(real) }
        let found = URL(fileURLWithPath: String(cString: real), isDirectory: true)
        guard let parts = LocalPath.components(found.path), let root = LocalPath.components(cryptexApplications),
              parts.starts(with: root), isStandardLocation(found, home: home) else { return nil }
        return found
    }
}

/// The verified identity behind a saved link. No path, name, window title or argument is ever stored.
///
/// A strict identity names who signed the app: Apple, or a team with its designated requirement. A local identity
/// names only the bundle identifier. It is for apps in the application folders that are signed ad hoc or with a
/// certificate of the user's own, such as web apps that a browser installs. Another build with the same identifier
/// in those folders then counts as the same app.
struct LinkApp: Equatable, Sendable {
    let bundleID: String
    /// Empty for Apple's own apps, which carry no team identifier, and for a local identity.
    let team: String
    let requirement: String

    init?(bundleID: String, team: String, requirement: String) {
        guard Self.allows(bundleID) else { return nil }
        if team.isEmpty {
            // Without a team, Apple's identifiers need a requirement of Apple's, and all others exactly the local form.
            // Bytes are compared, since two different strings can be equal as text.
            let local = requirement.utf8.elementsEqual(Self.localRequirement(bundleID).utf8)
            guard LinkPolicy.isApple(bundleID) ? !local && Self.acceptsRequirement(requirement) : local
            else { return nil }
        } else {
            guard Self.acceptsIdentity(team: team, requirement: requirement) else { return nil }
        }
        self.bundleID = bundleID
        self.team = team
        self.requirement = requirement
    }

    /// Nil for Apple's identifiers, which always need Apple's signature.
    static func local(_ bundleID: String) -> LinkApp? {
        LinkApp(bundleID: bundleID, team: "", requirement: localRequirement(bundleID))
    }

    /// The identifier's alphabet is restricted, so it is safe inside the quotes.
    static func localRequirement(_ bundleID: String) -> String { "identifier \"\(bundleID)\"" }

    var isLocal: Bool { team.isEmpty && !LinkPolicy.isApple(bundleID) }

    /// Whether this identity, confirmed just now, may take the place of the saved one. A local identity never
    /// replaces a strict one, since that would let any build with the same identifier inherit the link.
    func mayReplace(_ saved: LinkApp) -> Bool { !isLocal || saved.isLocal }

    static func allows(_ bundleID: String) -> Bool { LinkPolicy.allows(bundleID) }
    static func isStandardLocation(_ url: URL) -> Bool { LinkPolicy.isStandardLocation(url) }
    /// Who may have signed an app with a strict identity. Compiled together with the identifier.
    static func signer(_ bundleID: String) -> String {
        LinkPolicy.isApple(bundleID) ? "(anchor apple or (\(distributed)))" : distributed
    }

    /// Mac App Store or Developer ID.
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
