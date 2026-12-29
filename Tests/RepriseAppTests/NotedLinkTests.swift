import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

/// The links that windows get back after a restart. Fake windows only.
@MainActor
struct NotedLinkTests {
    private final class Window {}
    private let here = UUID(), there = UUID()

    private func entry(_ number: UInt32, pid: Int32 = 10) -> HiddenWindow { HiddenWindow(pid: pid, started: 1.25, number: number) }

    private func zone(_ index: Int, fixed: Bool = false) throws -> SharedZone {
        try #require(SharedZone(display: UUID().uuidString, template: .preset(.thirds), index: index, fixed: fixed))
    }

    private func folder(_ body: (QuitNote, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(QuitNote(directory: directory), directory.appendingPathComponent(QuitNote.name))
    }

    @Test func linksAndZonesSurviveTheNote() throws {
        let plan = RestoreRules.Plan(workspaces: [here, there], zones: [here: try zone(1), there: try zone(2, fixed: true)])
        try folder { note, file in
            note.write([], links: [NotedLink(window: entry(1), plan: plan)])
            let found = note.takeAll()
            #expect(found.windows.isEmpty && found.links.map(\.window) == [entry(1)] && found.links[0].plan == plan)
            #expect(!FileManager.default.fileExists(atPath: file.path))
            note.write([entry(1)], links: [NotedLink(window: entry(1), plan: plan)], now: Date() - QuitNote.lifetime - 1)
            #expect(note.takeAll().links.isEmpty)
        }
    }

    @Test func aNoteFromAnEarlierBuildHasNoLinks() throws {
        try folder { note, file in
            let text = """
            {"version":1,"written":\(Date().timeIntervalSinceReferenceDate),"windows":[{"pid":10,"started":1.25,"number":1}]}
            """
            try Data(text.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            let found = note.takeAll()
            #expect(found.windows == [entry(1)] && found.links.isEmpty)
        }
    }

    @Test func tooManyLinksNeverCostTheHiddenWindows() throws {
        try folder { note, _ in
            let links = (0..<900).map { NotedLink(window: entry(UInt32($0)), plan: .init(workspaces: [here, there], zones: [:])) }
            note.write([entry(1)], links: links)
            let found = note.takeAll()
            #expect(found.windows == [entry(1)] && found.links.isEmpty)
        }
    }

    @Test func windowsThatLookAlikeAreNotedOnlyWithTheSameLinks() {
        let first = RestoreRules.Plan(workspaces: [here], zones: [:]), second = RestoreRules.Plan(workspaces: [there], zones: [:])
        let pair = [entry(1), entry(2)]
        #expect(NotedLink.list([(pair, first), (pair, first)]).map(\.window) == pair)
        #expect(NotedLink.list([(pair, first), (pair, second), ([entry(3)], second)]).map(\.window) == [entry(3)])
        #expect(NotedLink.list([([entry(1)], .init(workspaces: [], zones: [:]))]).isEmpty)
    }

    @Test func severalWindowsOfOneAppGetTheirOwnLinks() throws {
        let first = Window(), second = Window()
        let plans = [RestoreRules.Plan(workspaces: [here], zones: [here: try zone(0)]), .init(workspaces: [there], zones: [:])]
        let noted = NotedLinks<Window>([NotedLink(window: entry(1), plan: plans[0]), NotedLink(window: entry(2), plan: plans[1])])
        var linked: [(Window, RestoreRules.Plan)] = []
        // The second is not in view yet.
        var count = noted.attempt(find: { _ in [(first, [entry(1)])] }, link: { linked.append(($0, $1)); return .linked })
        #expect(count == 1 && noted.links.map(\.window) == [entry(2)])
        var wanted: [HiddenWindow] = []
        count = noted.attempt(find: { wanted = $0; return [(second, [entry(2)])] },
                              link: { linked.append(($0, $1)); return .linked })
        #expect(count == 1 && wanted == [entry(2)])
        #expect(noted.links.isEmpty && linked[0].0 === first && linked[1].0 === second && linked.map(\.1) == plans)
    }

    @Test func aRefusalIsFinalButAFailureIsTriedAgain() {
        let window = Window(), plan = RestoreRules.Plan(workspaces: [here], zones: [:])
        let noted = NotedLinks<Window>([NotedLink(window: entry(1), plan: plan)])
        #expect(noted.attempt(find: { _ in [(window, [self.entry(1)])] }, link: { _, _ in .later }) == 0)
        #expect(noted.links.count == 1)
        #expect(noted.attempt(find: { _ in [(window, [self.entry(1)])] }, link: { _, _ in .skipped }) == 0)
        #expect(noted.links.isEmpty)
    }

    @Test func twoThatLookAlikeAreBothLinked() {
        let plan = RestoreRules.Plan(workspaces: [here], zones: [:]), pair = [entry(1), entry(2)]
        let noted = NotedLinks<Window>(pair.map { NotedLink(window: $0, plan: plan) })
        #expect(noted.attempt(find: { _ in [(Window(), pair), (Window(), pair)] }, link: { _, _ in .linked }) == 2)
        #expect(noted.links.isEmpty)
    }

    @Test func theReportCountsTheLatestReasonForEachAppWithoutNames() {
        var log = LinkLog()
        #expect(!log.report.contains("Sparade appar"))
        log.add(.busy, for: "test.secret.a")
        log.add(.linked, for: "test.secret.a")
        log.add(.linked, for: "test.secret.b")
        log.add(.several, for: "test.secret.c")
        log.add(returned: 2, lost: 1)
        #expect(log.report.hasSuffix("Sparade appar, senaste försöket:\nKopplades: 2\nAppen har flera fönster: 1"))
        #expect(log.report.contains("Samma koppling igen: 2\n") && !log.report.contains("secret"))
        #expect(Set(RestoreCode.allCases.map(\.text)).count == RestoreCode.allCases.count)
    }

    @Test func theNoteCountsWhatWasLeftOutAndTheReportSaysWhy() throws {
        try folder { note, _ in
            note.write([], missed: [.noAnswer, .noAnswer, .alike])
            let found = note.takeAll()
            #expect(found.links.isEmpty && found.missed == [.noAnswer: 2, .alike: 1])
            note.write([], missed: [.alike], now: Date() - QuitNote.lifetime - 1)
            #expect(note.takeAll().missed.isEmpty)
            var log = LinkLog()
            #expect(!log.report.contains("noterades"))
            log.missed = found.missed
            #expect(log.report.hasSuffix("vid avslutet:\nAppen svarade inte: 2\nGick inte att skilja från ett annat fönster: 1"))
            #expect(Set(NoteGap.allCases.map(\.text)).count == NoteGap.allCases.count)
        }
    }
}
