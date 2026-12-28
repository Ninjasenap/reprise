import Darwin
import Foundation

/// Private references only. The opener must separately verify the file, volume and app scope.
public struct ProjectResources: Equatable, Codable, Sendable {
    public static let empty = ProjectResources()
    public let tabs: [String]
    public let chat: String?
    public let document: URL?
    public var hasContent: Bool { hasWeb || document != nil }
    package var hasWeb: Bool { !tabs.isEmpty || chat != nil }

    /// Preview and delivery preserve the same tab order. An explicit chat link
    /// already present in the tabs must not produce an extra request.
    package var webLinks: [String] {
        guard let chat, !tabs.contains(chat) else { return tabs }
        return tabs + [chat]
    }

    /// A one-time recall may omit either group. It cannot change a reference
    /// or submit only part of the one-shot web batch.
    package func isSelection(of original: Self) -> Bool {
        (document == nil || document == original.document)
            && (!hasWeb || (tabs == original.tabs && chat == original.chat))
    }

    private static let maximumTabs = 8
    private static let maximumWebBytes = 2_048
    private static let maximumFileBytes = 4_096
    private enum Failure: Error { case tabs, chat, document, malformed }

    private init() {
        tabs = []
        chat = nil
        document = nil
    }

    public init(tabs: [String], chat: String?, document: URL?) throws {
        guard tabs.count <= Self.maximumTabs, tabs.allSatisfy(Self.validTab) else { throw Failure.tabs }
        if let chat {
            let prefix = "https://chatgpt.com/c/"
            guard chat.utf8.count == prefix.utf8.count + 36, chat.hasPrefix(prefix),
                  UUID(uuidString: String(chat.dropFirst(prefix.count))) != nil else { throw Failure.chat }
        }
        if let document, !Self.validDocument(document) { throw Failure.document }
        self.tabs = tabs
        self.chat = chat
        self.document = document
    }

    private static func validTab(_ raw: String) -> Bool {
        guard raw.utf8.count <= maximumWebBytes,
              let parts = URLComponents(string: raw, encodingInvalidCharacters: false),
              parts.scheme?.lowercased() == "https",
              let host = parts.host, validHost(host),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return false }
        let authority = host + (parts.port.map { ":\($0)" } ?? "")
        guard raw.dropFirst(8) == authority + parts.percentEncodedPath else { return false }

        // Decode one segment at a time so an escaped separator cannot change the path.
        for segment in parts.percentEncodedPath.split(separator: "/") {
            guard let text = segment.removingPercentEncoding, text != ".", text != "..",
                  text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
                  text.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\%?#@;=&")) == nil,
                  !sensitiveSegments.contains(text.lowercased()) else { return false }
        }
        return true
    }

    private static let sensitiveSegments: Set<String> = [
        "auth", "authorization", "oauth", "oauth2", "login", "sso", "password", "token",
        "access_token", "session", "sessionid", "signed", "signature", "sig", "x-amz-signature"
    ]

    private static func validHost(_ host: String) -> Bool {
        if host.hasPrefix("[") && host.hasSuffix("]") {
            var address = in6_addr()
            return inet_pton(AF_INET6, String(host.dropFirst().dropLast()), &address) == 1
        }
        return host.utf8.count <= 253 && host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            (1...63).contains($0.utf8.count) && $0.first != "-" && $0.last != "-"
                && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    private static func validDocument(_ url: URL) -> Bool {
        guard url.baseURL == nil, url.isFileURL, !url.hasDirectoryPath,
              url.absoluteString.utf8.count <= maximumFileBytes,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.host == "", parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil,
              let path = parts.percentEncodedPath.removingPercentEncoding,
              path.hasPrefix("/"), path.utf8.count < Int(PATH_MAX),
              path.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              !path.contains("\\"), !path.contains(/%[A-Fa-f0-9]{2}/),
              URL(fileURLWithPath: path, isDirectory: false).absoluteString == url.absoluteString else { return false }
        let segments = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        guard !segments.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
              let filename = segments.last else { return false }
        return filename.count > 5 && filename.lowercased().hasSuffix(".docx")
    }

    private struct Key: CodingKey, Hashable {
        let stringValue: String
        var intValue: Int? { nil }
        init?(intValue: Int) { return nil }
        init(stringValue: String) { self.stringValue = stringValue }
        static let tabs = Self(stringValue: "tabs")
        static let chat = Self(stringValue: "chat")
        static let document = Self(stringValue: "document")
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        guard Set(values.allKeys).isSubset(of: [.tabs, .chat, .document]) else { throw Failure.malformed }
        var entries = try values.nestedUnkeyedContainer(forKey: .tabs)
        var tabs: [String] = []
        while !entries.isAtEnd {
            guard tabs.count < Self.maximumTabs else { throw Failure.tabs }
            tabs.append(try entries.decode(String.self))
        }
        var document: URL?
        if let raw = try values.decodeIfPresent(String.self, forKey: .document) {
            guard raw.utf8.count <= Self.maximumFileBytes,
                  let url = URL(string: raw, encodingInvalidCharacters: false), url.absoluteString == raw
            else { throw Failure.document }
            document = url
        }
        try self.init(tabs: tabs, chat: values.decodeIfPresent(String.self, forKey: .chat), document: document)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(tabs, forKey: .tabs)
        try values.encodeIfPresent(chat, forKey: .chat)
        try values.encodeIfPresent(document?.absoluteString, forKey: .document)
    }
}

/// Keep incidental string conversion and diagnostic reflection free of private references.
extension ProjectResources: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "ProjectResources(tabs: \(tabs.count), chat: \(chat != nil), document: \(document != nil))"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["tabCount": tabs.count, "hasChat": chat != nil, "hasDocument": document != nil])
    }
}
