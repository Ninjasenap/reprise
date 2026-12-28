import Foundation

/// Public proposal format. Discovery needs no catalogue, model or permission grant.
public enum ConfigurationSchema {
    public static let version = 1
    public static let maxBytes = 16_384
    public static let maxOperations = 24

    /// Machine-readable syntax for width ratios.
    public struct RatioFormat: Encodable, Sendable {
        public let separators = ["/", ","]
        public let mixedSeparators = false
        public let spacesAroundSeparators = true
        public let numberFormat = "unsigned ASCII decimal integer without leading zeros"
        public let minColumns = ZoneTemplate.columnRange.lowerBound
        public let maxColumns = ZoneTemplate.columnRange.upperBound
        public let minWidth = ZoneTemplate.minimumWidth
        public let sum = 100
        public let example = "26/37/37"

        static let widths = RatioFormat()
    }

    /// Machine-readable syntax for a display target. This is static text and never describes a real screen.
    public struct DisplayFormat: Encodable, Sendable {
        public let alias = "current"
        public let aliasCaseSensitive = true
        public let alternative = "UUID"
        public let whenOmitted = "projectWide"

        static let target = DisplayFormat()
    }

    public struct Setting: Encodable, Sendable {
        public enum Sensitivity: String, Encodable, Sendable {
            case privateLabel, projectMetadata, privateIdentifier, privateResource
        }
        public enum Reset: String, Encodable, Sendable {
            case explicitValueRequired, setDefaultValue, useClearZones
        }

        public let key: String
        public let field: String
        public let scope = "project"
        public let type = "string"
        public let sensitivity: Sensitivity
        public let reset: Reset
        public let defaultValue: String?
        /// Literal choices and ratioFormat are alternatives when both appear.
        public let allowedValues: [String]?
        public let ratioFormat: RatioFormat?
        public let displayFormat: DisplayFormat?
        public let minCharacters: Int?
        public let maxCharacters: Int?
        public let maxUTF8Bytes: Int?
        public let rules: [String]

        init(key: String, field: String, sensitivity: Sensitivity, reset: Reset,
             defaultValue: String? = nil, allowedValues: [String]? = nil,
             minCharacters: Int? = nil, maxCharacters: Int? = nil, maxUTF8Bytes: Int? = nil,
             rules: [String] = [], ratioFormat: RatioFormat? = nil,
             displayFormat: DisplayFormat? = nil) {
            self.key = key
            self.field = field
            self.sensitivity = sensitivity
            self.reset = reset
            self.defaultValue = defaultValue
            self.allowedValues = allowedValues
            self.displayFormat = displayFormat
            self.ratioFormat = ratioFormat
            self.minCharacters = minCharacters
            self.maxCharacters = maxCharacters
            self.maxUTF8Bytes = maxUTF8Bytes
            self.rules = rules
        }
    }

    public struct Operation: Encodable, Sendable {
        public let op: String
        public let required: [String]
        public let optional: [String]
        /// Minimum number of optional fields that must be present.
        public let minOptional: Int
        /// Maps a required field to the one field that may replace it. Supply exactly one of the two.
        public let alternatives: [String: String]?
        public let rules: [String]

        init(op: String, required: [String], optional: [String] = [],
             minOptional: Int = 0, alternatives: [String: String]? = nil, rules: [String] = []) {
            self.op = op
            self.alternatives = alternatives
            self.required = required
            self.optional = optional
            self.minOptional = minOptional
            self.rules = rules
        }
    }

    public static let settings: [Setting] = [
        Setting(key: "project.name", field: "name", sensitivity: .privateLabel, reset: .explicitValueRequired,
                minCharacters: 1, maxCharacters: ProjectBook.maximumNameLength,
                maxUTF8Bytes: ProjectBook.maximumNameBytes,
                rules: ["Trim surrounding spaces before counting grapheme clusters.",
                        "Names must be unique after lowercasing.",
                        "Require visible text without control characters or line breaks.",
                        "Reject default ignorable code points except variation selectors."]),
        Setting(key: "project.layout", field: "layout", sensitivity: .projectMetadata, reset: .setDefaultValue,
                defaultValue: ZoneLayout.focus.rawValue, allowedValues: ZoneLayout.allCases.map(\.rawValue),
                rules: ["Use a preset listed in allowedValues or a percentage string matching ratioFormat.",
                        "A ratio creates a one-row custom template named in canonical form, such as 26/37/37."],
                ratioFormat: .widths),
        Setting(key: "project.zones.name", field: "name", sensitivity: .privateLabel, reset: .useClearZones,
                minCharacters: 1, maxCharacters: ZoneTemplate.maximumNameLength,
                maxUTF8Bytes: ZoneTemplate.maximumNameBytes,
                rules: ["The zones, saveTemplate and forgetTemplate operations use this field for the template name.",
                        "For zones and saveTemplate, trim surrounding spaces before counting grapheme clusters.",
                        "Require visible text without control characters or line breaks.",
                        "Reject default ignorable code points except variation selectors.",
                        "The zones and saveTemplate operations replace a saved template whose lowercased name matches.",
                        "For forgetTemplate, supply the exact saved name, including case and spaces."]),
        Setting(key: "project.widths", field: "widths", sensitivity: .projectMetadata, reset: .useClearZones,
                rules: ["ASCII decimal integers separated by either slashes or commas, never both.",
                        "ASCII spaces are allowed only around separators. Signs, percent signs and leading zeros are rejected.",
                        "Use \(ZoneTemplate.columnRange.lowerBound) to \(ZoneTemplate.columnRange.upperBound) columns.",
                        "Each width is a percentage of at least \(ZoneTemplate.minimumWidth). The sum must be 100."],
                ratioFormat: .widths),
        Setting(key: "project.rows", field: "rows", sensitivity: .projectMetadata, reset: .useClearZones,
                allowedValues: ZoneTemplate.rowRange.map { String($0) }),
        Setting(key: "project.display", field: "display", sensitivity: .privateIdentifier, reset: .useClearZones,
                minCharacters: DisplayFormat.target.alias.count, maxCharacters: 36, maxUTF8Bytes: 36,
                rules: ["Only zones and clearZones accept display. Omitting it targets the project-wide custom zones.",
                        "Use the exact case-sensitive alias current for the screen captured when opening the Reprise menu for review.",
                        "Reprise shows that screen locally and rechecks it before applying. No UUID is needed for current.",
                        "Alternatively, use a 36-character display UUID provided by the user. It is stored in uppercase.",
                        "Never guess display IDs. Snapshots never return them."],
                displayFormat: .target),
        Setting(key: "project.learning", field: "learning", sensitivity: .projectMetadata, reset: .setDefaultValue,
                defaultValue: String(ProjectOptions.empty.learning), allowedValues: ["false"],
                rules: ["Disabling learning clears this project's local learning history.",
                        "Enabling learning requires separate manual consent."]),
        Setting(key: "project.highContrast", field: "highContrast", sensitivity: .projectMetadata,
                reset: .setDefaultValue, defaultValue: String(ProjectOptions.empty.highContrast),
                allowedValues: ["true", "false"]),
        Setting(key: "project.previewDelay", field: "previewDelay", sensitivity: .projectMetadata,
                reset: .setDefaultValue, defaultValue: String(ProjectOptions.empty.previewDelay),
                minCharacters: 3, maxCharacters: 4, maxUTF8Bytes: 4,
                rules: ["Milliseconds as an ASCII decimal integer from 150 to 1500 without spaces, signs or leading zeros."]),
        Setting(key: "project.dragModifier", field: "dragModifier", sensitivity: .projectMetadata,
                reset: .setDefaultValue, defaultValue: ProjectOptions.empty.dragModifier.rawValue,
                allowedValues: ZoneModifier.allCases.map(\.rawValue)),
        Setting(key: "project.tabs", field: "tabs", sensitivity: .privateResource, reset: .setDefaultValue,
                defaultValue: "", minCharacters: 0,
                rules: ["Up to 8 URLs separated by LF, without empty lines. An empty string clears all tabs.",
                        "Each URL must use HTTPS and fit in 2048 UTF-8 bytes.",
                        "Reject credentials, queries, fragments and authentication-related path segments."]),
        Setting(key: "project.chat", field: "chat", sensitivity: .privateResource, reset: .setDefaultValue,
                defaultValue: "", minCharacters: 0, maxCharacters: 58, maxUTF8Bytes: 58,
                rules: ["Use https://chatgpt.com/c/ followed by a UUID.",
                        "Omit to preserve the current chat. An empty string clears it."])
    ]

    /// Settings for fields listed in Operation.alternatives. Kept apart so version 1 settings stay unchanged.
    public static let alternativeSettings: [Setting] = [
        Setting(key: "project.heights", field: "heights", sensitivity: .projectMetadata, reset: .useClearZones,
                rules: ["Only zones and saveTemplate accept heights. It replaces rows. Supply exactly one of the two.",
                        "Example for three columns: 100|60/40|25/25/50.",
                        "Separate columns with | from left to right, in the same order and number as widths.",
                        "Within a column, separate heights with / from top to bottom. Use 100 for an undivided column.",
                        "Heights are percentages as ASCII decimal integers. Each column must sum to 100.",
                        "Spaces, commas, semicolons, signs, percent signs, leading zeros and empty parts are rejected.",
                        "Each cell must be at least \(ZoneTemplate.minimumHeight) percent high.",
                        "Use at most \(ZoneTemplate.maximumSplits) cells per column and \(ZoneTemplate.maximumZones) cells in total."])
    ]

    public static let operations: [Operation] = [
        Operation(op: "create", required: ["op", "name"], optional: ["layout"],
                  rules: ["A ratio layout keeps focus as the preset fallback.",
                          "A ratio also saves and applies a one-row project-wide template."]),
        Operation(op: "rename", required: ["op", "id", "name"]),
        Operation(op: "layout", required: ["op", "id", "layout"],
                  rules: ["A preset also clears project-wide custom zones. Display overrides remain.",
                          "A ratio keeps the current preset as fallback, then saves and applies a one-row project-wide template.",
                          "A ratio replaces a saved template with the same canonical name. Display overrides remain."]),
        Operation(op: "remove", required: ["op", "id"]),
        Operation(op: "zones", required: ["op", "id", "name", "widths", "rows"], optional: ["display"],
                  alternatives: ["rows": "heights"],
                  rules: ["Use rows for equal rows in every column, or heights to split each column independently.",
                          "Sets the project-wide custom zones, or one display override when display is present.",
                          "Also saves the template. Each project supports up to 8 display overrides and 12 saved templates."]),
        Operation(op: "clearZones", required: ["op", "id"], optional: ["display"],
                  rules: ["Without display, clears only the project-wide custom zones and falls back to layout.",
                          "With display, clears only that override and falls back to the project-wide zones.",
                          "Saved templates remain."]),
        Operation(op: "saveTemplate", required: ["op", "id", "name", "widths", "rows"],
                  alternatives: ["rows": "heights"],
                  rules: ["Use rows for equal rows in every column, or heights to split each column independently.",
                          "Changes only the saved list. Project and display layouts remain in use.",
                          "New and replaced templates go first. An identical template keeps its position.",
                          "Each project supports up to 12 saved templates."]),
        Operation(op: "forgetTemplate", required: ["op", "id", "name"],
                  rules: ["Removes only the saved copy. Project and display layouts remain in use.",
                          "Match the exact UTF-8 name without trimming. An unknown name rejects the proposal.",
                          "Use a name supplied by the user. Snapshots expose only the count."]),
        Operation(op: "preferences", required: ["op", "id"],
                  optional: ["learning", "highContrast", "previewDelay", "dragModifier"], minOptional: 1,
                  rules: ["Omitted preferences remain unchanged."]),
        Operation(op: "resources", required: ["op", "id", "tabs"], optional: ["chat"],
                  rules: ["Replaces the whole tab list. Snapshots cannot return the current URLs.",
                          "Always preserves the linked document, which proposals cannot read or change."])
    ]

    /// Check only field membership. ProjectBook and the app still validate values and live state.
    public static func acceptsFields(_ change: [String: String]) -> Bool {
        guard let operation = operations.first(where: { $0.op == change["op"] }) else { return false }
        let alternatives = operation.alternatives ?? [:]
        let allowed = operation.required + operation.optional + alternatives.values
        return operation.required.allSatisfy { field in
            let replaced = alternatives[field].map { change[$0] != nil } ?? false
            return (change[field] != nil) != replaced
        }
            && change.keys.allSatisfy(allowed.contains)
            && operation.optional.filter { change[$0] != nil }.count >= operation.minOptional
    }

    /// Advisory geometry for a single proposed layout. No catalogue or authority is implied.
    private struct LayoutPreviewFormat: Encodable {
        let flag = "--preview-layout"
        let version = 1
        let input = "One UTF-8 JSON object on stdin, terminated by EOF."
        let maxBytes = LayoutPreviewRequest.maxBytes
        let required = ["version", "project", "revision", "command", "width", "height"]
        let project = "One UUID in uppercase or lowercase from an approved snapshot."
        let revision = "Positive Int64 from that snapshot. Rechecked only in the app."
        let command = "Spara layout 26/37/37 i två rader som Planering"
        let savedTemplateCommand = "Spara mall 26/37/37 som Skrivrum"
        let savedTemplateEffect = "Proposes only a saved template. The workspace default and display layouts stay in use."
        let maxCommandBytes = 512
        let dimensions = "Usable width and height in integer points, 1 to 65536. Each cell needs at least one point on each axis."
        let result = "Numbered zones from the top left. Review the proposal object or the unchanged preview text separately in the active workspace editor."
        let appliesChanges = false
    }

    private struct Document: Encodable {
        let layoutPreview = LayoutPreviewFormat()
        let version = ConfigurationSchema.version
        let maxBytes = ConfigurationSchema.maxBytes
        let minOperations = 1
        let maxOperations = ConfigurationSchema.maxOperations
        let minProjects = 1
        let maxProjects = ProjectBook.maximumProjects
        let required = ["version", "revision", "changes"]
        let additionalFields = false
        let duplicateFields = false
        let types = ["version": "integer", "revision": "positiveInt64", "changes": "array"]
        let operationKey = "op"
        let operationFieldType = "string"
        let id = "Existing project UUID from the snapshot."
        let removalRequires = ["inactiveProject", "noAttachedWindows"]
        let revisionMustMatchSnapshot = true
        let batchMustChangeState = true
        let approvalRequired = true
        /// Snapshot values are strings. These summaries are not proposal fields.
        let readOnlySnapshotFields = [
            "hasResources": "\"true\" when a tab, chat or document is linked, otherwise \"false\".",
            "hasCustomZones": "\"true\" when project-wide custom zones are set, otherwise \"false\".",
            "displayCount": "Number of display overrides, as a decimal string.",
            "savedCount": "Number of saved templates, as a decimal string."
        ]
        let settings = ConfigurationSchema.settings
        let alternativeSettings = ConfigurationSchema.alternativeSettings
        let operations: [Operation]
    }

    public static func encoded() throws -> Data {
        try encoded(singleProject: false)
    }

    package static func encoded(singleProject: Bool) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let allowed = singleProject ? operations.filter { supportsSingleProject($0.op) } : operations
        return try encoder.encode(Document(operations: allowed))
    }

    /// Opt in deliberately. Adding a catalogue operation never expands the scoped export.
    static func supportsSingleProject(_ operation: String) -> Bool {
        switch operation {
        case "rename", "layout", "zones", "clearZones", "saveTemplate", "forgetTemplate",
             "preferences", "resources": true
        default: false
        }
    }
}
