import Foundation
import Testing
@testable import RepriseProbe

struct TabOrderTests {
    private let base = URL(string: "http://127.0.0.1:8080/00000000-0000-4000-8000-000000000001/")!

    private func word(_ value: Int) -> Data {
        withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) }
    }

    private func command(_ id: UInt8, _ body: Data = Data()) -> Data {
        word(body.count + 1).prefix(2) + Data([id]) + body
    }

    private var snapshot: Data {
        var data = Data("SNSS".utf8) + word(3) + command(255)
        data += command(34, word(11) + word(0))
        data += command(131, Data(count: 12)) + command(132, Data(count: 8))
        for (i, path) in ["A/1", "A/2", "A/3", "B/1", "B/2", "B/3"].enumerated() {
            let tab = word(41 + i)
            data += command(0, word(11 + i / 3) + tab)
            data += command(2, tab + word(i % 3))
            data += command(7, tab + word(0))
            let url = Data((base.absoluteString + path).utf8)
            var navigation = tab + word(0) + word(url.count) + url
            while !navigation.count.isMultiple(of: 4) { navigation.append(0) }
            navigation += word(0) + word(0) + word(1) // Empty title, empty state, transition
            data += command(6, word(navigation.count) + navigation)
        }
        return data
    }

    private func withFixture(_ check: (URL, URL) throws -> Void) throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("Reprise-Edge-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let sessions = root.appendingPathComponent("Default/Sessions", isDirectory: true)
        try files.createDirectory(at: sessions, withIntermediateDirectories: true)
        try check(root, sessions.appendingPathComponent("Session_123456"))
    }

    @Test func requiresBothWindowMembershipAndFinalOrder() throws {
        try withFixture { root, file in
            try snapshot.write(to: file)
            #expect(TabOrder.confirmed(in: root, base: base))
            let other = URL(string: "http://127.0.0.1:8080/00000000-0000-4000-8000-000000000002/")!
            #expect(!TabOrder.confirmed(in: root, base: other))

            let exchangeWindows = command(0, word(12) + word(41)) + command(0, word(11) + word(44))
            let exchangePositions = command(2, word(41) + word(1)) + command(2, word(42) + word(0))
            for change in [exchangeWindows, exchangePositions] {
                try (snapshot + change).write(to: file)
                #expect(!TabOrder.confirmed(in: root, base: base))
            }
        }
    }

    @Test func rejectsInvalidRecordsAndUnknownFormats() throws {
        try withFixture { root, file in
            let valid = snapshot
            let invalid: [Data] = [
                valid.dropLast(), valid.prefix(4) + word(5) + valid.dropFirst(8),
                valid + command(255), valid + Data([0, 0]), valid + command(6, word(300)),
                valid + command(131, Data(count: 8)), valid + command(132, Data(count: 12)),
                valid + command(133, Data(count: 8))
            ]
            for data in invalid {
                try data.write(to: file)
                #expect(!TabOrder.confirmed(in: root, base: base))
            }
        }
    }

    @Test func rejectsSymlinksToValidSnapshotsAndDirectories() throws {
        try withFixture { root, file in
            let files = FileManager.default
            let target = root.appendingPathComponent("snapshot")
            try snapshot.write(to: target)
            try files.createSymbolicLink(at: file, withDestinationURL: target)
            #expect(!TabOrder.confirmed(in: root, base: base))
            try files.removeItem(at: file)
            try files.moveItem(at: target, to: file)
            let sessions = file.deletingLastPathComponent()
            let moved = root.appendingPathComponent("moved", isDirectory: true)
            try files.moveItem(at: sessions, to: moved)
            try files.createSymbolicLink(at: sessions, withDestinationURL: moved)
            #expect(!TabOrder.confirmed(in: root, base: base))
        }
    }
}
