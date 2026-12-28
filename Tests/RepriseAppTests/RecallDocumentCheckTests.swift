import Foundation
import RepriseCore
import RepriseMac
import Testing
@testable import RepriseApp

@MainActor
struct RecallDocumentCheckTests {
    private struct Stale: Error {}
    private enum Callback { case inspect, approve }

    @MainActor
    private final class Probe {
        var stale = false
        var staleDuring: Callback?
        var availability = WordDocument.Availability.ready
        var consent = true
        private(set) var validations = 0
        private(set) var inspected: [URL] = []
        private(set) var messages: [String] = []
        private(set) var offered: [ProjectResources] = []

        func run(_ selection: ProjectResources) throws -> ProjectResources? {
            try RecallDocumentCheck.confirmed(
                selection,
                validate: {
                    validations += 1
                    if stale { throw Stale() }
                },
                inspect: { url in
                    inspected.append(url)
                    if staleDuring == .inspect { stale = true }
                    return availability
                },
                approveOmission: { message, remaining in
                    messages.append(message)
                    offered.append(remaining)
                    if staleDuring == .approve { stale = true }
                    return consent
                }
            )
        }
    }

    private let document = URL(fileURLWithPath: "/synthetic/Hemligt.docx", isDirectory: false)

    private func resources(web: Bool = true, word: Bool = true) throws -> ProjectResources {
        let a = "https://example.test/hemlig-a"
        let b = "https://example.test/hemlig-b"
        let chat = "https://chatgpt.com/c/00000000-0000-0000-0000-000000000001"
        return try ProjectResources(
            tabs: web ? [b, a, b] : [], chat: web ? chat : nil, document: word ? document : nil)
    }

    @Test func noSelectedDocumentValidatesWithoutMetadata() throws {
        for selection in [ProjectResources.empty, try resources(word: false)] {
            let probe = Probe()
            #expect(try probe.run(selection) == selection)
            #expect(probe.validations > 0)
            #expect(probe.inspected.isEmpty && probe.messages.isEmpty)
        }
    }

    @Test func readyReturnsOriginalAfterOneInspection() throws {
        for selection in [try resources(), try resources(web: false)] {
            let probe = Probe()
            #expect(try probe.run(selection) == selection)
            #expect(probe.inspected == [document])
            #expect(probe.messages.isEmpty)
        }
    }

    @Test(arguments: [WordDocument.Availability.missing, .uncertain], [true, false])
    func omissionRequiresConsent(availability: WordDocument.Availability, web: Bool) throws {
        let edge = try resources(web: web, word: false)
        for consent in [true, false] {
            let probe = Probe()
            probe.availability = availability
            probe.consent = consent
            let result = try probe.run(resources(web: web))
            #expect(result == (consent ? edge : nil))
            if consent { #expect(result?.tabs == edge.tabs) }
            #expect(probe.inspected == [document])
            #expect(probe.offered == [edge])
        }
    }

    @Test func staleBeforeStartStopsEveryCallback() throws {
        for selection in [ProjectResources.empty, try resources(word: false), try resources()] {
            let probe = Probe()
            probe.stale = true
            #expect(throws: Stale.self) { try probe.run(selection) }
            #expect(probe.inspected.isEmpty && probe.messages.isEmpty)
        }
    }

    @Test(arguments: [WordDocument.Availability.ready, .missing, .uncertain])
    func staleDuringInspectionStopsBeforeApproval(availability: WordDocument.Availability) throws {
        let probe = Probe(), selection = try resources()
        probe.availability = availability
        probe.staleDuring = .inspect
        #expect(throws: Stale.self) { try probe.run(selection) }
        #expect(probe.inspected.count == 1 && probe.messages.isEmpty)
    }

    @Test(arguments: [WordDocument.Availability.missing, .uncertain], [true, false])
    func staleDuringApprovalThrows(availability: WordDocument.Availability, consent: Bool) throws {
        let probe = Probe(), selection = try resources()
        (probe.availability, probe.consent, probe.staleDuring) = (availability, consent, .approve)
        #expect(throws: Stale.self) { try probe.run(selection) }
        #expect(probe.inspected.count == 1 && probe.messages.count == 1)
    }

    @Test func messagesAreDistinctConciseAndPrivate() throws {
        let probe = Probe()
        for availability in [WordDocument.Availability.missing, .uncertain] {
            probe.availability = availability
            _ = try probe.run(resources())
        }
        try #require(probe.messages.count == 2)
        let texts = probe.messages.map { $0.lowercased() }
        #expect(["hitta", "saknas"].contains { texts[0].contains($0) })
        #expect(["kontrollera", "verifiera"].contains { texts[1].contains($0) })
        #expect(texts[0] != texts[1])
        for text in texts {
            #expect(text.contains("länk") && text.count <= 200)
            for leak in ["/", "file:", "http", "hemlig", "synthetic", "example", "chatgpt", ".docx", "stale"] {
                #expect(!text.contains(leak))
            }
        }
    }
}
