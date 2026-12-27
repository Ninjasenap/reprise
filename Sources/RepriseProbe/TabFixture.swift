import Foundation
import Network

/// Disposable loopback server for the E1 (tabs) and E2 (profile isolation) experiments.
@MainActor
final class TabFixture {
    enum Failure: Error { case alreadyStarted, timedOut }
    private static let pages: Set<String> = ["A/1", "A/2", "A/3", "B/1", "B/2", "B/3", "X/1", "Y/1"]
    /// Last value reported per page. "?" means missing, blocked or unexpected storage.
    private(set) var markers: [String: String] = [:]
    /// Reports per page. Browsers may throttle timers in background tabs.
    private(set) var counts: [String: Int] = [:]
    private let token = UUID().uuidString.lowercased()
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var pending: CheckedContinuation<URL, any Error>?
    private var startTimeout: Task<Void, any Error>?

    func start() async throws -> URL {
        guard listener == nil else { throw Failure.alreadyStarted }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        markers = [:]
        counts = [:]
        // All callbacks arrive on the main queue, so assumeIsolated is valid.
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            MainActor.assumeIsolated { self.changed(state) }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            MainActor.assumeIsolated { self.accept(connection) }
        }
        return try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            startTimeout = Task { try await Task.sleep(for: .seconds(5)); self.stop(Failure.timedOut) }
            listener.start(queue: .main)
        }
    }
    func stop() { stop(CancellationError()) }

    private func stop(_ error: any Error) {
        settle(.failure(error))
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.cancel() }
        connections = [:]
    }
    private func settle(_ result: Result<URL, any Error>) {
        startTimeout?.cancel()
        startTimeout = nil
        pending?.resume(with: result)
        pending = nil
    }
    private func changed(_ state: NWListener.State) {
        switch state {
        case .ready:
            guard let port = listener?.port?.rawValue,
                  let url = URL(string: "http://127.0.0.1:\(port)/\(token)/") else { return stop(URLError(.badURL)) }
            settle(.success(url))
        case .waiting(let error), .failed(let error): stop(error)
        default: break
        }
    }
    private func accept(_ connection: NWConnection) {
        guard listener != nil, connections.count < 64 else { return connection.cancel() }
        connections[ObjectIdentifier(connection)] = connection
        connection.start(queue: .main)
        receive(connection, Data())
        // Drop idle or stalled sockets, including browser preconnects.
        Task { try? await Task.sleep(for: .seconds(5)); self.close(connection) }
    }
    private func close(_ connection: NWConnection) {
        connections[ObjectIdentifier(connection)] = nil
        connection.cancel()
    }
    private func receive(_ connection: NWConnection, _ previous: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { [weak self] data, _, done, error in
            guard let self else { return connection.cancel() }
            MainActor.assumeIsolated {
                let total = previous + (data ?? Data())
                if let end = total.range(of: Data("\r\n\r\n".utf8)) {
                    self.respond(connection, String(decoding: total[..<end.lowerBound], as: UTF8.self))
                } else if done || error != nil || total.count > 16_384 { self.close(connection) } else { self.receive(connection, total) }
            }
        }
    }
    private func respond(_ connection: NWConnection, _ head: String) {
        let request = head.prefix { !$0.isNewline }.split(separator: " ")
        var (status, body) = ("404 Not Found", "Not found")
        if request.count == 3, request[0] == "GET", request[1].hasPrefix("/\(token)/") {
            let route = String(request[1].dropFirst(token.count + 2)).components(separatedBy: "?")[0]
            let parts = route.split(separator: "/").map(String.init)
            if Self.pages.contains(route) {
                (status, body) = ("200 OK", html(route))
            } else if parts.count == 4, parts[0] == "report", Self.pages.contains("\(parts[1])/\(parts[2])") {
                let page = "\(parts[1])/\(parts[2])"
                markers[page] = ["A", "B", "X", "Y", "Z"].contains(parts[3]) ? parts[3] : "?"
                counts[page, default: 0] += 1
                (status, body) = ("200 OK", "ok")
            }
        }
        let policy = "default-src 'none'; script-src 'unsafe-inline'; connect-src 'self'"
        let headers = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\n"
            + "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: \(policy)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data((headers + body).utf8), contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { [weak self] _ in
            guard let self else { return connection.cancel() }
            MainActor.assumeIsolated { self.close(connection) }
        })
    }
    /// A and B report a fixed marker. X and Y write once per load, then report what storage actually holds.
    private func html(_ page: String) -> String {
        """
        <!doctype html><html lang="en"><meta charset="utf-8"><title>Reprise Fixture</title>
        <h1>Page \(page)</h1><p>Value: <output id="value"></output></p><script>
        const page = "\(page)", project = page[0], key = "reprise-fixture", stored = "XY".includes(project);
        if (stored && !location.search) {
          try { localStorage.setItem(key, project); } catch {}
          history.replaceState(null, "", location.pathname + "?reload");
          location.reload();
        }
        function report() {
          let value = project;
          if (stored) { try { value = localStorage.getItem(key) || "none"; } catch { value = "none"; } }
          document.getElementById("value").textContent = value;
          fetch(`../report/${page}/${encodeURIComponent(value)}`,
            { cache: "no-store", signal: AbortSignal.timeout(2000) }).catch(() => {});
        }
        if (!stored || performance.getEntriesByType("navigation")[0]?.type === "reload") {
          report(); setInterval(report, 300);
          if (project === "Y") setTimeout(() => { try { localStorage.setItem(key, "Z"); } catch {} }, 1600);
        }
        </script></html>
        """
    }
}
