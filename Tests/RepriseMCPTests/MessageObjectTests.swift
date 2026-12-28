import Foundation
import Testing
@testable import RepriseMCP

struct MessageObjectTests {
    private func decode(_ text: String) -> [String: Any]? { MessageObject.decode(Data(text.utf8)) }
    private func isRejected(_ text: String) -> Bool { decode(text) == nil }
    private func isRejected(bytes: [UInt8]) -> Bool { MessageObject.decode(Data(bytes)) == nil }

    private func isCFBoolean(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    @Test func byteLimitIncludesWhitespaceAndMultibyteCharacters() {
        let exact = #"{"v":""# + String(repeating: "å", count: 16_380) + #""}"#
        #expect(exact.utf8.count == 32_768)
        #expect(!isRejected(exact))
        #expect(isRejected(exact + " "))
        #expect(!isRejected("\t{}\t"))
    }

    @Test func arrayDepthIncludesRootObject() {
        func message(_ depth: Int) -> String {
            #"{"v":"# + String(repeating: "[", count: depth - 1) + "0"
                + String(repeating: "]", count: depth - 1) + "}"
        }
        #expect(!isRejected(message(16)))
        #expect(isRejected(message(17)))
        #expect(isRejected(message(10_000)))
    }

    @Test func enforcesObjectDepthLimit() {
        func message(depth: Int) -> String {
            String(repeating: #"{"v":"#, count: depth - 1)
                + "{}"
                + String(repeating: "}", count: depth - 1)
        }
        #expect(!isRejected(message(depth: 16)))
        #expect(isRejected(message(depth: 17)))
    }

    @Test(arguments: [
        #"{"method":"initialize","m\u0065thod":"tools/call"}"#,
        #"{"a":1,"a":2}"#,
        #"{"a":1,"a":1}"#,
        #"{"a":1,"\u0061":2}"#,
        #"{"/":1,"\/":2}"#,
        #"{"":1,"":2}"#,
        #"{"outer":{"a":1,"a":2}}"#,
        #"{"list":[0,[{"a":1,"b":2,"a":3}]]}"#,
        #"{"list":[{"a":1},{"b":1,"\u0062":2}]}"#,
    ])
    func rejectsDuplicateKeys(_ text: String) {
        #expect(isRejected(text))
    }

    @Test(arguments: [
        #"{"\u00e9":1,"e\u0301":2}"#,
        #"{"é":1,"e\#u{301}":2}"#,
        #"{"é":1,"e\u0301":2}"#,
        #"{"å":1,"a\u030a":2}"#,
        #"{"ä":1,"a\u0308":2}"#,
        #"{"Ö":1,"O\u0308":2}"#,
        #"{"list":[{"för":1,"fo\u0308r":2}]}"#,
    ])
    func rejectsCanonicallyEquivalentKeys(_ text: String) {
        #expect(isRejected(text))
    }

    @Test(arguments: [
        #"{"list":[{"a":1},{"a":2}]}"#,
        #"{"a":{"a":{"a":1}}}"#,
        #"{"x":{"é":1},"y":{"e\u0301":2}}"#,
        #"{"a":1,"A":2}"#,
        #"{"å":1,"ä":2,"ö":3,"a":4,"o":5}"#,
    ])
    func acceptsDistinctKeys(_ text: String) {
        #expect(!isRejected(text))
    }

    @Test(arguments: [
        "", " ", "[]", "1", "null", #""text""#,
        "{", "}", "{}}", "{}{}", "{} x", "{},",
        #"{"a":1,}"#, #"{"a":[1,]}"#, #"{"a":[,1]}"#, #"{"a":[1,,2]}"#, #"{,"a":1}"#,
        #"{"a":[1 2]}"#, #"{"a":1 "b":2}"#, #"{"a"}"#, #"{"a":}"#, #"{"a"::1}"#,
        #"{"a":[1}"#, #"{"a":{"b":1]}"#,
        #"{a:1}"#, #"{'a':1}"#, #"{1:1}"#, #"{null:1}"#,
        #"{"a":1/* comment */}"#, #"{"a":1}// comment"#,
        #"{"a":True}"#, #"{"a":tru}"#, #"{"a":truex}"#, #"{"a":nil}"#, #"{"a":undefined}"#,
    ])
    func rejectsMalformedStructure(_ text: String) {
        #expect(isRejected(text))
    }

    @Test(arguments: [
        #"{"a":"\u0000"}"#, #"{"\u0000":0}"#,
        #"{"a":"open}"#, #"{"a":"\"}"#, #"{"a":"\x41"}"#, #"{"a":"\'"}"#,
        #"{"a":"\u12"}"#, #"{"a":"\u12G4"}"#, #"{"a":"\U0041"}"#,
        #"{"a":"\ud83d"}"#, #"{"a":"\ude00"}"#, #"{"a":"\ud83dx"}"#,
        #"{"a":"\ud83d\u0041"}"#, #"{"a":"\ud83d\ud83d"}"#, #"{"\ud83d":1}"#,
    ])
    func rejectsMalformedStrings(_ text: String) {
        #expect(isRejected(text))
    }

    @Test func rejectsRawControlCharacters() {
        for control in UInt8(0)..<0x20 {
            let text = Array(#"{"v":"a"#.utf8) + [control] + Array(#"b"}"#.utf8)
            #expect(isRejected(bytes: text), "Control byte \(control) inside a string")
        }
        for control: UInt8 in [0x00, 0x0A, 0x0D, 0x0B, 0x0C] {
            #expect(isRejected(bytes: [control] + Array("{}".utf8)))
            #expect(isRejected(bytes: Array("{".utf8) + [control] + Array("}".utf8)))
            #expect(isRejected(bytes: Array("{}".utf8) + [control]))
        }
    }

    @Test(arguments: [
        [0xC3], [0x80], [0xFF], [0xC0, 0xAF], [0xED, 0xA0, 0x80], [0xF4, 0x90, 0x80, 0x80],
    ] as [[UInt8]])
    func rejectsInvalidUTF8(_ sequence: [UInt8]) {
        #expect(isRejected(bytes: Array(#"{"v":""#.utf8) + sequence + Array(#""}"#.utf8)))
    }

    @Test func rejectsBOMAndOtherEncodings() throws {
        #expect(isRejected(bytes: [0xEF, 0xBB, 0xBF] + Array("{}".utf8)))
        for encoding: String.Encoding in [.utf16, .utf16LittleEndian, .utf16BigEndian, .utf32] {
            let data = try #require(#"{"a":1}"#.data(using: encoding))
            #expect(MessageObject.decode(data) == nil)
        }
    }

    @Test func preservesBooleansAndNull() throws {
        let object = try #require(decode(#"{"t":true,"f":false,"n":null,"one":1,"zero":0}"#))
        #expect(isCFBoolean(object["t"]))
        #expect(isCFBoolean(object["f"]))
        #expect((object["t"] as? NSNumber)?.boolValue == true)
        #expect((object["f"] as? NSNumber)?.boolValue == false)
        #expect(object["n"] is NSNull)
        #expect(!isCFBoolean(object["one"]))
        #expect(!isCFBoolean(object["zero"]))
    }

    @Test func keepsLookalikeStringsAsStrings() throws {
        let object = try #require(decode(#"{"t":"true","n":"null","i":"1","o":"{}"}"#))
        #expect(object["t"] as? String == "true")
        #expect(object["n"] as? String == "null")
        #expect(object["i"] as? String == "1")
        #expect(object["o"] as? String == "{}")
        #expect(!(object["t"] is NSNumber))
        #expect(!(object["i"] is NSNumber))
    }

    @Test func ignoresDelimitersInsideStrings() throws {
        let object = try #require(decode(
            #"{"a:b,{[":"]},:\"{[","slash":"\\","next":"\\\",\"x\":1","deep":"[[[[[[[[[[[[[[[[[[[["}"#
        ))
        #expect(object.count == 4)
        #expect(object["a:b,{["] as? String == #"]},:"{["#)
        #expect(object["slash"] as? String == #"\"#)
        #expect(object["next"] as? String == #"\","x":1"#)
    }

    @Test func decodesEscapes() throws {
        let object = try #require(decode(
            #"{"lines":"a\nb\r\n\tc","slash":"\/","emoji":"\ud83d\ude00","swedish":"\u00e5\u00e4\u00f6"}"#
        ))
        #expect(object["lines"] as? String == "a\nb\r\n\tc")
        #expect(object["slash"] as? String == "/")
        #expect(object["emoji"] as? String == "\u{1F600}")
        #expect(object["swedish"] as? String == "\u{E5}\u{E4}\u{F6}")
    }

    @Test func preservesInt64Range() throws {
        let object = try #require(decode(
            #"{"max":9223372036854775807,"min":-9223372036854775808,"big":9007199254740993}"#
        ))
        #expect((object["max"] as? NSNumber)?.int64Value == Int64.max)
        #expect((object["min"] as? NSNumber)?.int64Value == Int64.min)
        #expect((object["big"] as? NSNumber)?.int64Value == 9_007_199_254_740_993)
    }

    @Test(arguments: [
        ("0", 0), ("-0", 0), ("0.0", 0), ("0e5", 0), ("1.5", 1.5), ("-0.25", -0.25),
        ("1e3", 1_000), ("2.5E+2", 250), ("125e-3", 0.125),
    ] as [(String, Double)])
    func acceptsFiniteNumbers(_ token: String, _ expected: Double) throws {
        let object = try #require(decode(#"{"v":\#(token)}"#))
        let number = try #require(object["v"] as? NSNumber)
        #expect(number.doubleValue == expected)
    }

    @Test(arguments: [
        "01", "-01", "00", "+1", "-", "--1", ".5", "-.5", "1.", "1.e2", "1e", "1e+", "1e+-2",
        "0x10", "1_000", "1,5", "NaN", "Infinity", "-Infinity", "1f",
    ])
    func rejectsMalformedNumbers(_ token: String) {
        #expect(isRejected(#"{"v":\#(token)}"#))
    }

    @Test(arguments: [
        "9223372036854775808", "-9223372036854775809",
        "1e309", "-1e309", "99e308", "1e-400", "0.001e-308",
        "1e999999999", "0e999999999", "1e-9223372036854775808", "1e99999999999999999999",
    ])
    func rejectsOutOfRangeNumbers(_ token: String) {
        #expect(isRejected(#"{"v":\#(token)}"#))
    }

    @Test func rejectsEnormousDigitCounts() {
        let digits = String(repeating: "1", count: 5_000)
        let zeros = String(repeating: "0", count: 5_000)
        for token in [digits, "0.\(digits)", "0.\(zeros)", "0.\(zeros)1", "1e\(zeros)1"] {
            #expect(isRejected(#"{"v":\#(token)}"#))
        }
    }
}
