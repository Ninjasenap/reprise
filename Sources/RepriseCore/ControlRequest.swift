import Foundation

/// What a local assistant may ask the running app to do. Parsing is pure, and nothing here has any effect.
/// The app decides whether the request happens now, after a question to the user or not at all.
package struct ControlRequest: Equatable, Sendable {
    package enum Tool: String, CaseIterable, Sendable {
        case status = "reprise_status"
        case windows = "reprise_windows"
        case findApps = "reprise_find_apps"
        case switchWorkspace = "reprise_switch_workspace"
        case arrange = "reprise_arrange_workspace"
        case configure = "reprise_configure"
        case undo = "reprise_undo"

        package var isReadOnly: Bool { [.status, .windows, .findApps].contains(self) }
    }

    /// Who wanted this. The assistant states it, and the app cannot verify it.
    package enum Initiative: String, CaseIterable, Sendable { case user, agent }

    package struct App: Equatable, Sendable {
        package let name: String
        /// Counted from one. Nil links the app without a zone.
        package let zone: Int?
        /// Counted from one, in the order of `reprise_status`. Nil means the screen in use.
        package let display: Int?
        /// A number from `reprise_windows`. Nil means the app's latest window.
        package let window: Int?

        package init(name: String, zone: Int?, display: Int?, window: Int? = nil) {
            self.name = name
            self.zone = zone
            self.display = display
            self.window = window
        }
    }

    package struct Layout: Equatable, Sendable {
        package let widths: [Int]
        package let heights: [[Int]]?
    }

    package struct Arrangement: Equatable, Sendable {
        /// A name or an identifier. Nil means the active workspace.
        package let workspace: String?
        /// Creates the workspace if no workspace has that name.
        package let create: Bool
        package let layout: Layout?
        package let apps: [App]
        package let remove: [String]
        package let show: Bool
    }

    package struct Settings: Equatable, Sendable {
        package let linkAutomatically: Bool?
        package let unlinkMinimized: Bool?
        package let reopenApps: Bool?

        package init(linkAutomatically: Bool?, unlinkMinimized: Bool?, reopenApps: Bool?) {
            self.linkAutomatically = linkAutomatically
            self.unlinkMinimized = unlinkMinimized
            self.reopenApps = reopenApps
        }

        package var isEmpty: Bool { linkAutomatically == nil && unlinkMinimized == nil && reopenApps == nil }
    }

    package enum Action: Equatable, Sendable {
        case status
        case windows
        case findApps(String)
        case switchWorkspace(String)
        case arrange(Arrangement)
        case configure(changes: [[String: String]], settings: Settings)
        case undo

        package var isReadOnly: Bool {
            switch self {
            case .status, .windows, .findApps: true
            default: false
            }
        }
    }

    package enum Failure: Error, Equatable { case format, tool, argument(String) }

    package static let version = 1
    package static let maximumApps = 12
    package static let maximumReason = 200
    package static let maximumClient = 40
    package static let maximumName = 100

    package let client: String
    package let action: Action
    package let initiative: Initiative
    package let reason: String?

    package init(client: String, action: Action, initiative: Initiative = .user, reason: String? = nil) {
        self.client = client
        self.action = action
        self.initiative = initiative
        self.reason = reason
    }

    /// The envelope that the helper sends. Arguments are passed on as they are and checked by the app.
    package static func envelope(client: String, tool: Tool, arguments: [String: Any]) throws -> Data {
        let object: [String: Any] = ["version": version, "client": client, "tool": tool.rawValue, "arguments": arguments]
        guard JSONSerialization.isValidJSONObject(object) else { throw Failure.format }
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    package init(_ data: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Self.integer(object["version"]) == Self.version,
              let name = object["tool"] as? String, let arguments = object["arguments"] as? [String: Any]
        else { throw Failure.format }
        guard let tool = Tool(rawValue: name) else { throw Failure.tool }
        let common: Set<String> = tool.isReadOnly ? [] : ["requested_by", "reason"]
        if let unknown = Set(arguments.keys).subtracting(common.union(Self.fields(tool))).min() {
            throw Failure.argument(unknown)
        }
        client = Self.label(object["client"] as? String, limit: Self.maximumClient) ?? "En AI"
        reason = Self.label(try Self.text(arguments, "reason"), limit: Self.maximumReason)
        if tool.isReadOnly {
            initiative = .user
        } else {
            // Required, so that an assistant never acts on its own idea by leaving it out.
            guard let value = try Self.text(arguments, "requested_by").flatMap(Initiative.init(rawValue:))
            else { throw Failure.argument("requested_by") }
            initiative = value
        }
        action = try Self.action(tool, arguments)
    }

    package static func fields(_ tool: Tool) -> Set<String> {
        switch tool {
        case .status, .windows, .undo: []
        case .findApps: ["query"]
        case .switchWorkspace: ["workspace"]
        case .arrange: ["workspace", "create", "widths", "heights", "apps", "remove_apps", "show"]
        case .configure: ["changes", "settings"]
        }
    }

    private static func action(_ tool: Tool, _ arguments: [String: Any]) throws -> Action {
        switch tool {
        case .status: return .status
        case .windows: return .windows
        case .undo: return .undo
        case .findApps: return .findApps(try text(arguments, "query") ?? "")
        case .switchWorkspace:
            guard let workspace = try name(arguments, "workspace")
            else { throw Failure.argument("workspace") }
            return .switchWorkspace(workspace)
        case .arrange: return .arrange(try arrangement(arguments))
        case .configure: return try configuration(arguments)
        }
    }

    private static func arrangement(_ arguments: [String: Any]) throws -> Arrangement {
        let workspace = try name(arguments, "workspace")
        let create = try flag(arguments, "create") ?? false
        guard !create || workspace != nil else { throw Failure.argument("workspace") }

        var layout: Layout?
        let heights = try text(arguments, "heights")
        if let raw = try text(arguments, "widths") {
            guard let widths = ZoneTemplate.parseWidths(raw) else { throw Failure.argument("widths") }
            let rows = try heights.map { raw in
                guard let rows = ZoneTemplate.parseHeights(raw, columns: widths.count)
                else { throw Failure.argument("heights") }
                return rows
            }
            layout = Layout(widths: widths, heights: rows)
        } else if heights != nil { throw Failure.argument("widths") }

        var apps: [App] = []
        if let raw = arguments["apps"], !(raw is NSNull) {
            guard let list = raw as? [[String: Any]], list.count <= maximumApps else { throw Failure.argument("apps") }
            for item in list {
                guard Set(item.keys).isSubset(of: ["app", "zone", "display", "window"]),
                      let name = try name(item, "app") else { throw Failure.argument("apps") }
                apps.append(App(name: name, zone: try number(item, "zone", in: 1...ZoneTemplate.maximumZones),
                                display: try number(item, "display", in: 1...16),
                                window: try number(item, "window", in: 1...Int(Int32.max))))
            }
        }
        var remove: [String] = []
        if let raw = arguments["remove_apps"], !(raw is NSNull) {
            guard let list = raw as? [String], list.count <= maximumApps else { throw Failure.argument("remove_apps") }
            remove = list.compactMap { label($0, limit: maximumName) }
            guard remove.count == list.count else { throw Failure.argument("remove_apps") }
        }
        guard create || layout != nil || !apps.isEmpty || !remove.isEmpty else { throw Failure.argument("apps") }
        return Arrangement(workspace: workspace, create: create, layout: layout, apps: apps, remove: remove,
                           show: try flag(arguments, "show") ?? true)
    }

    private static func configuration(_ arguments: [String: Any]) throws -> Action {
        var changes: [[String: String]] = []
        if let raw = arguments["changes"], !(raw is NSNull) {
            guard let list = raw as? [[String: String]], list.count <= ConfigurationSchema.maxOperations
            else { throw Failure.argument("changes") }
            changes = list
        }
        var settings = Settings(linkAutomatically: nil, unlinkMinimized: nil, reopenApps: nil)
        if let raw = arguments["settings"], !(raw is NSNull) {
            guard let values = raw as? [String: Any],
                  Set(values.keys).isSubset(of: ["link_automatically", "unlink_minimized", "reopen_apps"])
            else { throw Failure.argument("settings") }
            settings = Settings(linkAutomatically: try flag(values, "link_automatically"),
                                unlinkMinimized: try flag(values, "unlink_minimized"),
                                reopenApps: try flag(values, "reopen_apps"))
        }
        guard !changes.isEmpty || !settings.isEmpty else { throw Failure.argument("changes") }
        return .configure(changes: changes, settings: settings)
    }

    // MARK: - Values

    private static func text(_ values: [String: Any], _ key: String) throws -> String? {
        guard let raw = values[key], !(raw is NSNull) else { return nil }
        guard let value = raw as? String, value.utf8.count <= 1_024 else { throw Failure.argument(key) }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A name can end up in a question to the user, so it gets the same treatment as other shown text.
    private static func name(_ values: [String: Any], _ key: String) throws -> String? {
        guard let raw = try text(values, key) else { return nil }
        guard let name = label(raw, limit: maximumName) else { throw Failure.argument(key) }
        return name
    }

    /// JSONSerialization represents numbers and booleans with the same class.
    private static func flag(_ values: [String: Any], _ key: String) throws -> Bool? {
        guard let raw = values[key], !(raw is NSNull) else { return nil }
        guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID()
        else { throw Failure.argument(key) }
        return number.boolValue
    }

    private static func number(_ values: [String: Any], _ key: String, in range: ClosedRange<Int>) throws -> Int? {
        guard let raw = values[key], !(raw is NSNull) else { return nil }
        guard let value = integer(raw), range.contains(value) else { throw Failure.argument(key) }
        return value
    }

    private static func integer(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number.doubleValue)
    }

    /// Text that Reprise shows. One line without invisible characters, so it cannot imitate another message.
    private static func label(_ raw: String?, limit: Int) -> String? {
        guard let raw else { return nil }
        let kept = raw.unicodeScalars.map { scalar -> Character in
            scalar.properties.isWhitespace || CharacterSet.controlCharacters.contains(scalar) ? " " : Character(scalar)
        }
        let visible = String(String.UnicodeScalarView(kept.flatMap(\.unicodeScalars).filter {
            !$0.properties.isDefaultIgnorableCodePoint
        }))
        let line = visible.split(separator: " ").joined(separator: " ")
        guard !line.isEmpty else { return nil }
        return line.count <= limit ? line : line.prefix(limit - 1) + "…"
    }
}

/// What the app answers. `text` is for the assistant to read.
package struct ControlReply: Codable, Equatable, Sendable {
    package let ok: Bool
    package let text: String

    package init(ok: Bool, text: String) {
        self.ok = ok
        self.text = text
    }
}

/// How much an assistant may do on its own initiative. A request from the user is always carried out at once.
package enum ControlAutonomy: String, CaseIterable, Sendable {
    case ask, idle, always

    /// The user must have been away from the keyboard and pointer for this long.
    package static let idleSeconds = 120.0

    /// `watching` is true while something keeps the display awake, such as a call or a film.
    package func permits(_ initiative: ControlRequest.Initiative, idle: Double, watching: Bool) -> Bool {
        if initiative == .user { return true }
        return switch self {
        case .ask: false
        case .idle: idle >= Self.idleSeconds && !watching
        case .always: true
        }
    }
}

/// Suggestions that the user has turned down recently. Kept in memory only.
package struct ControlRefusals: Sendable {
    package static let pause = Duration.seconds(600)
    private var entries: [String: ContinuousClock.Instant] = [:]

    package init() {}

    package mutating func add(_ key: String, now: ContinuousClock.Instant = .now) {
        entries = entries.filter { $0.value > now }
        entries[key] = now + Self.pause
    }

    package func holds(_ key: String, now: ContinuousClock.Instant = .now) -> Bool {
        entries[key].map { now < $0 } ?? false
    }
}
