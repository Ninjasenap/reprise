import Foundation

/// Strictly decode one offline request. The session owns all JSON-RPC interpretation.
enum MessageObject {
    static func decode(_ data: Data) -> [String: Any]? {
        guard data.count <= MessageLines.limit, !data.starts(with: [0xEF, 0xBB, 0xBF]),
              String(data: data, encoding: .utf8) != nil,
              let fields = fieldCount(Array(data)),
              let root = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
              uniqueKeyCount(in: root) == fields else { return nil }

        // Bridge only after checking canonical key equality at every level.
        return root as? [String: Any]
    }

    /// JSONSerialization collapses repeated keys and permits trailing commas.
    /// Count separators before decoding and bound nesting before Foundation can recurse.
    private static func fieldCount(_ bytes: [UInt8]) -> Int? {
        var index = 0, depth = 0, fields = 0
        var quoted = false, escaped = false, comma = false
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if quoted {
                guard byte >= 0x20 else { return nil }
                if escaped { escaped = false }
                else if byte == UInt8(ascii: "\\") { escaped = true }
                else if byte == UInt8(ascii: "\"") { quoted = false }
                continue
            }
            switch byte {
            case 9, 32: continue
            case 0..<0x20: return nil
            case UInt8(ascii: "\""): quoted = true
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                depth += 1
                guard depth <= 16 else { return nil }
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                guard !comma, depth > 0 else { return nil }
                depth -= 1
            case UInt8(ascii: ":"): fields += 1
            case UInt8(ascii: "-"), 48...57:
                let start = index - 1
                while index < bytes.count, "0123456789eE+-.".utf8.contains(bytes[index]) { index += 1 }
                guard boundedNumber(bytes[start..<index]) else { return nil }
            default: break
            }
            comma = byte == UInt8(ascii: ",")
        }
        return !quoted && depth == 0 ? fields : nil
    }

    /// Foundation checks the grammar but may round extreme numbers or underflow to zero.
    private static func boundedNumber(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard bytes.count <= 64 else { return false }
        let token = String(decoding: bytes, as: UTF8.self)
        guard token.contains(where: { ".eE".contains($0) }) else { return Int64(token) != nil }
        let parts = token.split(omittingEmptySubsequences: false) { $0 == "e" || $0 == "E" }
        if parts.count > 1 {
            guard parts.count == 2, let exponent = Int(parts[1]), (-308...308).contains(exponent)
            else { return false }
        }
        let digits = parts[0].filter(\.isNumber)
        guard digits.count <= 38, let value = Double(token) else { return false }
        return digits.allSatisfy { $0 == "0" } ? value.isZero : value.isNormal
    }

    /// NSDictionary may keep two distinct spellings that compare equal as Swift strings.
    private static func uniqueKeyCount(in value: Any) -> Int? {
        var count = 0
        if let object = value as? NSDictionary {
            var keys = Set<String>()
            for (raw, child) in object {
                guard let key = raw as? String, !key.utf8.contains(0), keys.insert(key).inserted,
                      let nested = uniqueKeyCount(in: child) else { return nil }
                count += 1 + nested
            }
        } else if let array = value as? NSArray {
            for child in array {
                guard let nested = uniqueKeyCount(in: child) else { return nil }
                count += nested
            }
        } else if let number = value as? NSNumber {
            guard number.doubleValue.isFinite else { return nil }
        } else if let text = value as? String, text.utf8.contains(0) {
            return nil
        }
        return count
    }
}
