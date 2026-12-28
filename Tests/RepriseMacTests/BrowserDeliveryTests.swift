import AppKit
import ApplicationServices
import RepriseCore
import Testing
@testable import RepriseMac

/// Synthetic transport only. No event is sent and no app is launched.
@MainActor
private final class Probe {
    var allowed = true
    var current = true
    var failing: String?
    var onPreflight: @MainActor () -> Void = {}
    var onSend: @MainActor () async -> Void = {}
    private(set) var preflights = 0
    private(set) var sent: [String] = []
    private(set) var targets: Set<pid_t> = []

    private lazy var delivery = BrowserDelivery(transport: BrowserDelivery.Transport(
        permitted: { [unowned self] pid in await self.preflight(pid) },
        send: { [unowned self] link, pid in try await self.record(link, pid) }
    ))

    func deliver(_ links: [String]) async throws -> Bool {
        let resources = try ProjectResources(tabs: links, chat: nil, document: nil)
        return try await delivery.deliver(resources, to: 4242) {
            guard self.current else { throw CancellationError() }
        }
    }

    private func preflight(_ pid: pid_t) -> Bool {
        preflights += 1
        targets.insert(pid)
        onPreflight()
        return allowed
    }

    private func record(_ link: String, _ pid: pid_t) async throws {
        sent.append(link)
        targets.insert(pid)
        await onSend()
        if link == failing { throw CancellationError() }
    }
}

@MainActor
@Suite struct BrowserDeliveryTests {
    private let first = "https://example.invalid/1"
    private let second = "https://example.invalid/2"
    private let chat = "https://chatgpt.com/c/00000000-0000-4000-8000-000000000001"

    @Test func linksKeepOrderAndAppendChat() throws {
        let full = try ProjectResources(tabs: [first, second], chat: chat, document: nil)
        #expect(BrowserDelivery.links(in: full) == [first, second, chat])
        let empty = try ProjectResources(tabs: [], chat: nil, document: nil)
        #expect(BrowserDelivery.links(in: empty).isEmpty)
        let included = try ProjectResources(tabs: [chat, first], chat: chat, document: nil)
        #expect(BrowserDelivery.links(in: included) == [chat, first])
        let fallback = try ProjectResources(tabs: [], chat: chat, document: nil)
        #expect(BrowserDelivery.links(in: fallback) == [chat])
    }

    @Test func recoveredWindowsNeverStartDeliveryEvenWhenLinksChange() async throws {
        let delivery = BrowserDelivery.recovered()
        var preflightCalls = 0
        for tabs in [[first, second], [second], [], [first]] {
            let resources = try ProjectResources(tabs: tabs, chat: chat, document: nil)
            let sent = try await delivery.deliver(resources, to: 4242) {
                preflightCalls += 1
                throw CancellationError()
            }
            #expect(!sent && delivery.isRecovered)
        }
        #expect(preflightCalls == 0)
    }

    @Test func sendsInOrderOnceEvenIfLinksChange() async throws {
        let probe = Probe()
        let delivered = try await probe.deliver([first, second, chat])
        let repeated = try await probe.deliver([first])
        #expect(delivered)
        #expect(!repeated)
        #expect(probe.sent == [first, second, chat])
        #expect(probe.targets == [4242])
        #expect(probe.preflights == 3)
    }

    @Test func emptyDoesNotMarkDelivered() async throws {
        let probe = Probe()
        let empty = try await probe.deliver([])
        #expect(!empty)
        #expect(probe.preflights == 0)
        let delivered = try await probe.deliver([first])
        #expect(delivered)
    }

    @Test func denialSendsNothingAndMayBeRetried() async throws {
        let probe = Probe()
        probe.allowed = false
        await #expect(throws: BrowserDelivery.Failure.denied) { try await probe.deliver([first]) }
        #expect(probe.sent.isEmpty)
        probe.allowed = true
        let delivered = try await probe.deliver([first])
        #expect(delivered)
    }

    @Test func staleBeforePreflightDoesNothing() async {
        let probe = Probe()
        probe.current = false
        await #expect(throws: CancellationError.self) { try await probe.deliver([first]) }
        #expect(probe.preflights == 0)
        #expect(probe.sent.isEmpty)
    }

    @Test func staleDuringPreflightSendsNothing() async {
        let probe = Probe()
        probe.onPreflight = { [unowned probe] in probe.current = false }
        await #expect(throws: CancellationError.self) { try await probe.deliver([first]) }
        #expect(probe.sent.isEmpty)
    }

    @Test func partialSendBlocksReplay() async {
        let probe = Probe()
        probe.failing = second
        await #expect(throws: BrowserDelivery.Failure.uncertain) {
            try await probe.deliver([first, second, chat])
        }
        probe.failing = nil
        await #expect(throws: BrowserDelivery.Failure.uncertain) { try await probe.deliver([chat]) }
        #expect(probe.sent == [first, second])
        #expect(probe.preflights == 2)
    }

    @Test func staleAfterSendStopsAndBlocksReplay() async {
        let probe = Probe()
        probe.onSend = { [unowned probe] in probe.current = false }
        await #expect(throws: BrowserDelivery.Failure.uncertain) {
            try await probe.deliver([first, second])
        }
        probe.current = true
        await #expect(throws: BrowserDelivery.Failure.uncertain) { try await probe.deliver([first]) }
        #expect(probe.sent == [first])
    }

    @Test func revokedPermissionStopsTheBatchAndBlocksReplay() async {
        let probe = Probe()
        probe.onSend = { [unowned probe] in probe.allowed = false }
        await #expect(throws: BrowserDelivery.Failure.uncertain) {
            try await probe.deliver([first, second])
        }
        probe.allowed = true
        await #expect(throws: BrowserDelivery.Failure.uncertain) { try await probe.deliver([first]) }
        #expect(probe.sent == [first] && probe.preflights == 2)
    }

    @Test func ambiguousFirstSendCannotBeRepeated() async {
        let probe = Probe()
        probe.failing = first
        await #expect(throws: BrowserDelivery.Failure.uncertain) { try await probe.deliver([first]) }
        probe.failing = nil
        await #expect(throws: BrowserDelivery.Failure.uncertain) { try await probe.deliver([first]) }
        #expect(probe.sent == [first] && probe.preflights == 1)
    }

    @Test func reentrantDeliveryIsRejected() async throws {
        let probe = Probe()
        let link = second
        probe.onSend = { [unowned probe] in
            await #expect(throws: BrowserDelivery.Failure.busy) { try await probe.deliver([link]) }
        }
        let delivered = try await probe.deliver([first])
        #expect(delivered)
        #expect(probe.sent == [first])
    }

    @Test func eventCarriesExactlyOneLink() {
        let event = BrowserDelivery.Transport.event(first, pid: 4242)
        #expect(event.eventClass == AEEventClass(kInternetEventClass))
        #expect(event.eventID == AEEventID(kAEGetURL))
        #expect(event.numberOfItems == 1)
        #expect(event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue == first)
        #expect(BrowserDelivery.Transport.matches(event, link: first, pid: 4242))
        #expect(!BrowserDelivery.Transport.matches(event, link: first, pid: 4243))
        #expect(!BrowserDelivery.Transport.matches(event, link: second, pid: 4242))
    }

    @Test func sendDisallowsInteractionConsentPromptsAndRecording() {
        let mode = BrowserDelivery.Transport.sendMode
        let required = AESendMode(kAENeverInteract | kAEDontRecord | kAEDontReconnect | kAEDoNotPromptForUserConsent)
        #expect(mode & required == required)
        #expect(mode & AESendMode(kAEWaitReply) == AESendMode(kAEWaitReply))
        #expect(mode & AESendMode(kAECanInteract | kAECanSwitchLayer) == 0)
    }

    @Test func explicitReplyErrorsAreDetected() {
        func answer() -> NSAppleEventDescriptor {
            NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEAnswer),
                                   targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                   transactionID: AETransactionID(kAnyTransactionID))
        }
        let clean = answer()
        #expect(!BrowserDelivery.Transport.isError(clean))
        #expect(BrowserDelivery.Transport.isError(BrowserDelivery.Transport.event(first, pid: 4242)))

        let zero = answer()
        zero.setParam(NSAppleEventDescriptor(int32: 0), forKeyword: AEKeyword(keyErrorNumber))
        #expect(!BrowserDelivery.Transport.isError(zero))
        zero.setParam(NSAppleEventDescriptor(string: "fel"), forKeyword: AEKeyword(keyErrorString))
        #expect(BrowserDelivery.Transport.isError(zero))

        let numbered = answer()
        numbered.setParam(NSAppleEventDescriptor(int32: -1708), forKeyword: AEKeyword(keyErrorNumber))
        #expect(BrowserDelivery.Transport.isError(numbered))

        let described = answer()
        described.setParam(NSAppleEventDescriptor(string: "fel"), forKeyword: AEKeyword(keyErrorString))
        #expect(BrowserDelivery.Transport.isError(described))
        let malformed = answer()
        malformed.setParam(NSAppleEventDescriptor(string: "invalid"), forKeyword: AEKeyword(keyErrorNumber))
        #expect(BrowserDelivery.Transport.isError(malformed))
    }
}
