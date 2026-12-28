import Foundation

/// The name of a profile directory, as entered by the user. Only the live launcher checks that it exists.
package struct ProfileDirectory: Hashable, Sendable {
    package let name: String

    /// Accept only `Default` or `Profile N`, where N is 1 to 9999 without leading zeros.
    package init?(_ name: String) {
        let bytes = Array(name.utf8)
        if bytes != Array("Default".utf8) {
            let prefix = Array("Profile ".utf8)
            let digits = bytes.dropFirst(prefix.count)
            guard bytes.starts(with: prefix), (1...4).contains(digits.count), digits.first != 0x30,
                  digits.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        }
        self.name = name
    }
}

/// User-entered references to existing Edge profiles. Holds no browser data or credentials.
package struct ProfileBook: Equatable, Sendable {
    package enum Failure: String, LocalizedError {
        case label = "Ange ett unikt namn med 1 till 40 tecken, utan radbrytningar eller osynliga tecken."
        case directory = "Ange profilmappen exakt som Default eller Profile följt av ett nummer, till exempel Profile 2."
        case duplicate = "Profilmappen är redan sparad under ett annat namn. Välj den sparade profilen i menyn."
        case missing = "Profilkopplingen finns inte längre. Öppna menyn igen."
        case full = "Det går inte att spara fler Edge-profiler eller kopplingar."

        package var errorDescription: String? { rawValue }
    }

    package struct Profile: Identifiable, Equatable, Sendable {
        package let id: UUID
        package let label: String
        package let directory: ProfileDirectory
    }

    package struct Link: Equatable, Sendable {
        package let profile: UUID
        /// Open on a switch when no Edge process is running.
        package let reopen: Bool
        /// Open on a switch even while Edge is running. A separate consent from `reopen`.
        package var alongside = false
    }

    package static let maximumProfiles = 32
    package static let maximumLinks = 512

    package private(set) var profiles: [Profile] = []
    package private(set) var links: [UUID: Link] = [:]

    package init() {}

    package func profile(for workspace: UUID) -> Profile? {
        guard let link = links[workspace] else { return nil }
        return profiles.first { $0.id == link.profile }
    }

    package func reopens(_ workspace: UUID) -> Bool { links[workspace]?.reopen == true }

    package func opensAlongside(_ workspace: UUID) -> Bool { links[workspace]?.alongside == true }

    package func linkCount(_ profile: UUID) -> Int {
        links.values.reduce(0) { $0 + ($1.profile == profile ? 1 : 0) }
    }

    package static func validLabel(_ label: String) -> Bool {
        guard (1...40).contains(label.count), label.utf8.count <= 160,
              label == label.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return label.unicodeScalars.allSatisfy {
            switch $0.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned:
                return false
            default:
                return true
            }
        }
    }

    package func acceptsLabel(_ label: String) -> Bool {
        Self.validLabel(label) && !profiles.contains {
            $0.label.compare(label, options: .caseInsensitive) == .orderedSame
        }
    }

    @discardableResult
    package mutating func add(id: UUID = UUID(), label: String, directory name: String) throws -> Profile {
        guard profiles.count < Self.maximumProfiles else { throw Failure.full }
        guard acceptsLabel(label), !profiles.contains(where: { $0.id == id }) else { throw Failure.label }
        guard let directory = ProfileDirectory(name) else { throw Failure.directory }
        guard !profiles.contains(where: { $0.directory == directory }) else { throw Failure.duplicate }
        let profile = Profile(id: id, label: label, directory: directory)
        profiles.append(profile)
        return profile
    }

    /// Neither kind of automatic opening carries over to a different profile.
    package mutating func link(_ workspace: UUID, to profile: UUID) throws {
        guard profiles.contains(where: { $0.id == profile }) else { throw Failure.missing }
        guard links[workspace]?.profile != profile else { return }
        guard links[workspace] != nil || links.count < Self.maximumLinks else { throw Failure.full }
        links[workspace] = Link(profile: profile, reopen: false)
    }

    package mutating func setReopen(_ enabled: Bool, for workspace: UUID) throws {
        guard let link = links[workspace] else { throw Failure.missing }
        links[workspace] = Link(profile: link.profile, reopen: enabled, alongside: link.alongside)
    }

    package mutating func setAlongside(_ enabled: Bool, for workspace: UUID) throws {
        guard let link = links[workspace] else { throw Failure.missing }
        links[workspace] = Link(profile: link.profile, reopen: link.reopen, alongside: enabled)
    }

    package mutating func unlink(_ workspace: UUID) {
        links[workspace] = nil
    }

    /// Forget the reference and every workspace link to it. The Edge profile is not touched.
    package mutating func remove(_ profile: UUID) throws {
        guard profiles.contains(where: { $0.id == profile }) else { throw Failure.missing }
        profiles.removeAll { $0.id == profile }
        links = links.filter { $0.value.profile != profile }
    }
}
