import AppKit
import ApplicationServices
import RepriseCore

/// One-shot link handoff for a single dedicated browser session.
@MainActor
final class BrowserDelivery {
    struct Transport: Sendable {
        /// Must never prompt. Nothing has been sent when this returns or throws.
        let permitted: @Sendable (pid_t) async throws -> Bool
        /// Sends one link. Any thrown error is treated as an unknown outcome.
        let send: @Sendable (String, pid_t) async throws -> Void
    }

    enum Failure: String, LocalizedError {
        case denied = "Reprise saknar tillåtelse att skicka länkar till Microsoft Edge."
        case busy = "Reprise arbetar redan med arbetsytans Edge-fönster."
        case uncertain = "Reprise kunde inte bekräfta att alla länkar skickades till Edge. Kontrollera arbetsytans Edge-fönster. Länkarna skickas inte igen till det här fönstret."

        var errorDescription: String? { rawValue }
    }

    private enum State { case idle, active, delivered, blocked }

    /// Keep session identity independent of process IDs and object addresses.
    let identity = UUID()
    private var state = State.idle
    // A recovered window can be shown again, but it never gains a link transport.
    private let transport: Transport?

    private init() { transport = nil }

    static func recovered() -> BrowserDelivery { BrowserDelivery() }
    var isRecovered: Bool { transport == nil }

    var previewMode: ProjectBrowser.Preview.Mode {
        guard transport != nil else { return .recovered }
        switch state {
        case .idle: return .send
        case .delivered: return .reuse
        case .active, .blocked: return .uncertain
        }
    }

    init(transport: Transport) {
        self.transport = transport
    }

    /// Ordered tabs, then the explicit chat web fallback unless it is already a tab.
    nonisolated static func links(in resources: ProjectResources) -> [String] {
        resources.webLinks
    }

    func deliver(
        _ resources: ProjectResources, to pid: pid_t, check: @MainActor () throws -> Void
    ) async throws -> Bool {
        guard let transport else { return false }
        let links = Self.links(in: resources)
        guard !links.isEmpty else { return false }
        guard pid > 0 else { throw Failure.denied }
        switch state {
        case .delivered: return false
        case .active: throw Failure.busy
        case .blocked: throw Failure.uncertain
        case .idle: state = .active
        }
        // Only failures before the first send attempt may be retried.
        var attempted = false
        defer { if state == .active { state = attempted ? .blocked : .idle } }

        try check()
        for link in links {
            do {
                // Verify the signed process and permission off the main actor.
                // Recheck the window and current project after that suspension.
                let permitted = try await transport.permitted(pid)
                try check()
                guard permitted else { throw Failure.denied }
                attempted = true
                try await transport.send(link, pid)
                try check()
            } catch {
                if attempted { throw Failure.uncertain }
                throw error
            }
        }
        state = .delivered
        return true
    }
}

extension BrowserDelivery.Transport {
    // Permission may change between a successful preflight and the actual send.
    static let sendMode = AESendMode(kAEWaitReply | kAENeverInteract | kAEDontRecord
                                     | kAEDontReconnect | kAEDoNotPromptForUserConsent)

    /// Both blocking calls run off the main actor. Never retry a timed-out event.
    static func live(launched: Date) -> Self {
        Self(
            permitted: { pid in
                try await Task.detached(priority: .userInitiated) { () throws -> Bool in
                    try ProjectBrowser.verifyRunning(pid)
                    let target = NSAppleEventDescriptor(processIdentifier: pid)
                    return withExtendedLifetime(target) {
                        guard let address = target.aeDesc else { return false }
                        return AEDeterminePermissionToAutomateTarget(
                            address, AEEventClass(kInternetEventClass), AEEventID(kAEGetURL), false
                        ) == noErr
                    }
                }.value
            },
            send: { link, pid in
                try await Task.detached(priority: .userInitiated) { () throws -> Void in
                    let request = event(link, pid: pid)
                    guard matches(request, link: link, pid: pid), let raw = request.aeDesc
                    else { throw BrowserDelivery.Failure.uncertain }
                    // Recheck identity after the dispatch hop, immediately before sending.
                    try ProjectBrowser.verifyRunning(pid)
                    guard let current = NSRunningApplication(processIdentifier: pid), !current.isTerminated,
                          ProcessStart.of(pid: pid) == launched else { throw BrowserDelivery.Failure.uncertain }
                    var reply = AppleEvent()
                    // AESendMessage takes a timeout in ticks (60 per second).
                    let status = withExtendedLifetime(request) {
                        AESendMessage(raw, &reply, sendMode, 120)
                    }
                    guard status == noErr else {
                        AEDisposeDesc(&reply)
                        throw BrowserDelivery.Failure.uncertain
                    }
                    let response = NSAppleEventDescriptor(aeDescNoCopy: &reply)
                    guard !isError(response) else { throw BrowserDelivery.Failure.uncertain }
                }.value
            }
        )
    }

    static func event(_ link: String, pid: pid_t) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kInternetEventClass),
            eventID: AEEventID(kAEGetURL),
            targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(NSAppleEventDescriptor(string: link), forKeyword: AEKeyword(keyDirectObject))
        return event
    }

    static func matches(_ event: NSAppleEventDescriptor, link: String, pid: pid_t) -> Bool {
        guard pid > 0, event.eventClass == kInternetEventClass, event.eventID == kAEGetURL,
              let target = event.attributeDescriptor(forKeyword: AEKeyword(keyAddressAttr)),
              target.descriptorType == typeKernelProcessID,
              target.data == withUnsafeBytes(of: pid, { Data($0) }) else { return false }
        return event.numberOfItems == 1 && event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue == link
    }

    static func isError(_ reply: NSAppleEventDescriptor) -> Bool {
        guard reply.descriptorType == typeAppleEvent,
              reply.eventClass == kCoreEventClass, reply.eventID == kAEAnswer,
              reply.paramDescriptor(forKeyword: AEKeyword(keyErrorString)) == nil else { return true }
        if let number = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber)) {
            return number.descriptorType != typeSInt32 || number.int32Value != 0
        }
        return false
    }
}
