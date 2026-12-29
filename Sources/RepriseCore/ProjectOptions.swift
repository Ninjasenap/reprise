import Foundation

/// The workspace's pointer gesture. Layout shortcuts remain separate commands.
public enum ZoneModifier: String, Codable, Sendable, CaseIterable {
    case shift, option, shiftOption, controlOption, disabled
}

/// Private state for one project. Discovery never serializes this whole value.
public struct ProjectOptions: Equatable, Codable, Sendable {
    public static let empty = ProjectOptions()
    public var learning = false {
        didSet { if !learning { history = .empty } }
    }
    public var history = ZoneLearning.empty
    public var resources: ProjectResources = .empty
    public var custom: ZoneTemplate?
    public var byDisplay: [String: ZoneTemplate] = [:]
    public var saved: [ZoneTemplate] = []
    public var highContrast = false
    /// No longer used. Kept so that saved options still decode and keep their exact bytes.
    public var previewDelay = 420
    // Omit the default to preserve the canonical bytes of older SQLite payloads.
    private var zoneGesture: ZoneModifier?
    public var dragModifier: ZoneModifier {
        get { zoneGesture ?? .shift }
        set { zoneGesture = newValue == .shift ? nil : newValue }
    }

    /// The user's own icon. Omitted when automatic, like the gesture above.
    private var symbol: String?
    /// A symbol from `WorkspaceIcon.choices`, or nil for automatic. One that this version does not know is kept as it
    /// is saved but reads as automatic, so that it cannot make the catalogue unreadable.
    public var icon: String? {
        get { WorkspaceIcon.choice(symbol)?.symbol }
        set { symbol = WorkspaceIcon.choice(newValue)?.symbol }
    }

    public func validate() throws {
        guard zoneGesture != .shift, learning || history == .empty,
              (symbol?.utf8.count ?? 1) <= 128,
              byDisplay.count <= 8, saved.count <= 12, (150...1500).contains(previewDelay),
              byDisplay.keys.allSatisfy({ UUID(uuidString: $0)?.uuidString == $0 }),
              Set(saved.map { $0.name.lowercased() }).count == saved.count,
              (saved + Array(byDisplay.values) + [custom].compactMap { $0 })
                .allSatisfy({ $0.name.utf8.count <= 128 })
        else { throw ProjectBook.Failure.invalidCatalog }
    }

    public mutating func setTemplate(_ template: ZoneTemplate, display: String? = nil) throws {
        var next = self
        if let display { next.byDisplay[display] = template } else { next.custom = template }
        if template.presetLayout == nil { next.storeFirst(template) }
        try next.validate()
        self = next
    }

    /// Save a custom grid without applying it or reordering an identical entry.
    public mutating func saveTemplate(_ template: ZoneTemplate) throws {
        guard template.presetLayout == nil else { throw ZoneTemplate.Failure.invalidPreset }
        var next = self
        if !saved.contains(template) { next.storeFirst(template) }
        try next.validate()
        self = next
    }

    /// Only the exact saved spelling authorizes removal. In-use copies remain intact.
    public mutating func forgetTemplate(_ name: String) throws {
        guard let index = saved.firstIndex(where: { $0.name.utf8.elementsEqual(name.utf8) })
        else { throw ZoneTemplate.Failure.invalidName }
        var next = self
        next.saved.remove(at: index)
        try next.validate()
        self = next
    }

    private mutating func storeFirst(_ template: ZoneTemplate) {
        saved.removeAll { $0.name.lowercased() == template.name.lowercased() }
        saved.insert(template, at: 0)
    }
}

public extension ProjectBook.Project {
    func template(for display: String?) -> ZoneTemplate {
        display.flatMap { options.byDisplay[$0] } ?? options.custom ?? .preset(layout)
    }
}
