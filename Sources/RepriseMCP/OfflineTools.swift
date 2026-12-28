import Foundation
import RepriseCore

/// Offline, read-only tools. Transport and JSON-RPC framing live elsewhere.
enum OfflineTools {
    private static let previewName = "reprise_preview_layout"
    private static let schemaName = "reprise_configuration_schema"
    private static let invalidInput = "Ogiltig indata. Kontrollera fält, heltal, gränser och layoutkommando."

    static var list: [[String: Any]] {
        let hex = "[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}"
        let upperHex = "[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}"
        let side: [String: Any] = ["type": "integer", "minimum": 1, "maximum": 65536]
        let properties: [String: [String: Any]] = [
            "project": ["type": "string", "format": "uuid", "pattern": "^(\(hex)|\(upperHex))$"],
            "revision": ["type": "integer", "minimum": 1, "maximum": OfflineSession.maxSafeInteger],
            "version": ["type": "integer", "const": 1],
            "command": [
                "type": "string", "minLength": 1, "maxLength": 512,
                "description": "Swedish, up to 512 UTF-8 bytes. Use “Spara layout 50/50” for the workspace "
                    + "default, “Spara layout här 26/37/37 i två rader som Planering” for this display "
                    + "or “Spara mall 26/37/37 som Skrivrum” to save a template for later without applying it.",
            ],
            "width": side,
            "height": side,
        ]
        return [
            descriptor(
                previewName,
                "Preview a layout offline using the supplied usable area in points. Requires local approval to apply.",
                properties: properties),
            descriptor(
                schemaName,
                "Return the static configuration schema for single-project changes.",
                properties: [:]),
        ]
    }

    /// Returns nil for an unknown tool name.
    static func call(name: String, arguments: [String: Any]) throws -> [String: Any]? {
        switch name {
        case previewName:
            guard let request = previewRequest(arguments),
                  let preview = LayoutPreview(request)
            else { return result(invalidInput, isError: true) }
            return result(String(decoding: try preview.encoded(), as: UTF8.self), isError: false)
        case schemaName:
            guard arguments.isEmpty else { return result(invalidInput, isError: true) }
            let data = try ConfigurationSchema.encoded(singleProject: true)
            return result(String(decoding: data, as: UTF8.self), isError: false)
        default:
            return nil
        }
    }

    static func descriptor(
        _ name: String, _ description: String, properties: [String: [String: Any]], readOnly: Bool = true
    ) -> [String: Any] {
        [
            "name": name,
            "description": description,
            "inputSchema": [
                "type": "object", "properties": properties, "required": properties.keys.sorted(),
                "additionalProperties": false,
            ] as [String: Any],
            "annotations": ["readOnlyHint": readOnly, "destructiveHint": false, "openWorldHint": false],
        ]
    }

    static func result(_ text: String, isError: Bool) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": isError]
    }

    /// Only checked native values reach the encoder, never the caller's objects.
    private static func previewRequest(_ arguments: [String: Any]) -> LayoutPreviewRequest? {
        guard arguments.count == 6,
              let version = integer(arguments["version"]), let revision = integer(arguments["revision"]),
              revision <= OfflineSession.maxSafeInteger,
              let width = integer(arguments["width"]), let height = integer(arguments["height"]),
              let project = arguments["project"] as? String, project.utf8.count == 36,
              let command = arguments["command"] as? String, (1...512).contains(command.utf8.count)
        else { return nil }

        let fields: [String: Any] = [
            "version": version, "project": project, "revision": revision,
            "command": command, "width": width, "height": height,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: fields) else { return nil }
        return LayoutPreviewRequest(data)
    }

    /// Reject booleans and floating-point values before serialization can turn them into integers.
    private static func integer(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID(),
              !CFNumberIsFloatType(number) else { return nil }
        return number as? Int64
    }
}
