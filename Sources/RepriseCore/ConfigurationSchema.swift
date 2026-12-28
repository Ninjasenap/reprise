import Foundation

/// Public proposal format. Discovery needs no catalogue, model or permission grant.
public enum ConfigurationSchema {
    public static let version = 1
    public static let maxBytes = 16_384
    public static let maxOperations = 24

    public struct Setting: Encodable, Sendable {
        public enum Sensitivity: String, Encodable, Sendable { case privateLabel, projectMetadata }
        public enum Reset: String, Encodable, Sendable { case explicitValueRequired, setDefaultValue }

        public let key: String
        public let field: String
        public let scope = "project"
        public let type = "string"
        public let sensitivity: Sensitivity
        public let reset: Reset
        public let defaultValue: String?
        public let allowedValues: [String]?
        public let minCharacters: Int?
        public let maxCharacters: Int?
        public let maxUTF8Bytes: Int?
        public let rules: [String]
    }

    public struct Operation: Encodable, Sendable {
        public let op: String
        public let required: [String]
        public let optional: [String]
    }

    public static let settings = [
        Setting(key: "project.name", field: "name", sensitivity: .privateLabel, reset: .explicitValueRequired,
                defaultValue: nil, allowedValues: nil, minCharacters: 1,
                maxCharacters: ProjectBook.maximumNameLength, maxUTF8Bytes: ProjectBook.maximumNameBytes,
                rules: ["Trim surrounding spaces before counting grapheme clusters.",
                        "Names must be unique after lowercasing.",
                        "Require visible text without control characters or line breaks.",
                        "Reject default ignorable code points except variation selectors."]),
        Setting(key: "project.layout", field: "layout", sensitivity: .projectMetadata, reset: .setDefaultValue,
                defaultValue: ZoneLayout.focus.rawValue, allowedValues: ZoneLayout.allCases.map(\.rawValue),
                minCharacters: nil, maxCharacters: nil, maxUTF8Bytes: nil, rules: [])
    ]

    public static let operations = [
        Operation(op: "create", required: ["op", "name"], optional: ["layout"]),
        Operation(op: "rename", required: ["op", "id", "name"], optional: []),
        Operation(op: "layout", required: ["op", "id", "layout"], optional: []),
        Operation(op: "remove", required: ["op", "id"], optional: [])
    ]

    /// Check only field membership. ProjectBook and the app still validate values and live state.
    public static func acceptsFields(_ change: [String: String]) -> Bool {
        guard let operation = operations.first(where: { $0.op == change["op"] }) else { return false }
        let allowed = operation.required + operation.optional
        return operation.required.allSatisfy { change[$0] != nil } && change.keys.allSatisfy(allowed.contains)
    }

    private struct Document: Encodable {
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
        let settings = ConfigurationSchema.settings
        let operations = ConfigurationSchema.operations
    }

    public static func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(Document())
    }
}
