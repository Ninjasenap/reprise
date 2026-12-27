import Foundation

/// Scope identified by an opaque, stable ID. Never derive one from a window title.
enum AppScope: Hashable, Sendable {
    case account(id: String)
    case browserProfile(id: String)

    var isIdentified: Bool {
        switch self {
        case .account(let id), .browserProfile(let id): return !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

/// The caller resolves symlinks first. This type only validates and normalizes text.
struct InstalledApp: Hashable, Sendable {
    let installURL: URL
    let bundleID: String

    init?(canonicalURL: URL, bundleID: String) {
        let path = canonicalURL.path
        guard canonicalURL.isFileURL, canonicalURL.host?.isEmpty != false,
              canonicalURL.query == nil, canonicalURL.fragment == nil,
              path.hasPrefix("/"), path.hasSuffix(".app"), !bundleID.isEmpty,
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { return nil }
        // An explicit isDirectory avoids a disk lookup and unifies trailing slashes.
        self.installURL = URL(fileURLWithPath: path, isDirectory: true)
        self.bundleID = bundleID
    }
}

/// Positive evidence is tied to one install, since profile IDs can repeat across apps.
struct ScopeEvidence: Hashable, Sendable {
    let app: InstalledApp
    let scope: AppScope
}

enum AppLinkFailure: Error, Equatable {
    case collision, unbound, notInstalled, bindingMismatch, scopeUnverified
}

struct AppLink: Equatable, Sendable {
    let app: InstalledApp
    let scope: AppScope?

    /// `binding` must be previously verified. A nil `requirement` means no scope is needed.
    static func resolve(bundleID: String, binding: InstalledApp?, candidates: [InstalledApp],
                        requirement: AppScope?, evidence: ScopeEvidence?) throws(AppLinkFailure) -> AppLink {
        guard let binding else {
            let matches = Set(candidates.filter { $0.bundleID == bundleID })
            throw matches.count > 1 ? AppLinkFailure.collision : AppLinkFailure.unbound
        }
        guard binding.bundleID == bundleID else { throw AppLinkFailure.bindingMismatch }
        // Conflicting bundle IDs at the bound URL also fail this check.
        let installed = Set(candidates.filter { $0.installURL == binding.installURL })
        guard !installed.isEmpty else { throw AppLinkFailure.notInstalled }
        guard installed == [binding] else { throw AppLinkFailure.bindingMismatch }
        if let requirement {
            guard requirement.isIdentified, let evidence, evidence.app == binding,
                  evidence.scope == requirement else { throw AppLinkFailure.scopeUnverified }
        }
        return AppLink(app: binding, scope: requirement)
    }
}
