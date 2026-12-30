import Foundation

/// The name, version and build of the running copy, as its own bundle states them.
struct AboutInfo: Equatable, Sendable {
    static let title = "Om Reprise"
    /// For a copy that is not an app bundle, such as a development build. Nothing is made up.
    static let unknown = "Okänd"

    let name: String
    /// The version that the user sees, `CFBundleShortVersionString`.
    let version: String?
    /// The build number, `CFBundleVersion`.
    let build: String?

    init(info: [String: Any]) {
        func text(_ key: String) -> String? {
            guard let value = (info[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return value
        }
        name = text("CFBundleDisplayName") ?? text("CFBundleName") ?? "Reprise"
        version = text("CFBundleShortVersionString")
        build = text("CFBundleVersion")
    }

    static var current: AboutInfo { AboutInfo(info: Bundle.main.infoDictionary ?? [:]) }

    /// The same rows in the settings and in the dialog.
    var rows: [(label: String, value: String)] {
        [("Namn", name), ("Version", version ?? Self.unknown), ("Bygge", build ?? Self.unknown)]
    }

    /// One line for the dialog, such as "Version 0.1.2, bygge 3".
    var summary: String {
        "Version \(version ?? Self.unknown.lowercased()), bygge \(build ?? Self.unknown.lowercased())"
    }
}

extension AppDelegate {
    /// For a menu item: name, version and build in an ordinary dialog.
    func showAbout() {
        let about = AboutInfo.current
        _ = prompt(about.name, message: about.summary, button: "OK")
    }
}
