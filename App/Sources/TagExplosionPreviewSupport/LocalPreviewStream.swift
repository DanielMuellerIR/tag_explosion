import Foundation
import Network
import TagExplosionCore

/// AVPlayer lädt HLS über HTTP. Nur an 127.0.0.1 binden, pro Vorschau
/// einen neuen Port und Pfad verwenden. Kein Dateiserver und keine Ablage.
@MainActor
final class LocalPreviewStream {
    private let listener: NWListener
    private let prefix = "/" + UUID().uuidString + "/"
    @MainActor private final class Client {
        let connection: NWConnection
        var eof = false
        enum Phase { case waiting, sending, sent }
        var phase = Phase.waiting
        init(_ connection: NWConnection) { self.connection = connection }
    }

    private let resources: PreviewResources
    private var clients: [Client] = []
    private var ready = false
    private var closed = false

    convenience init(_ decoder: PreviewDecoder) throws {
        try self.init(resources: PreviewResources(load: PreviewPlaylist(decoder: decoder).resource))
    }

    init(resources: PreviewResources) throws {
        self.resources = resources
        let parameters = NWParameters.tcp
        parameters.acceptLocalOnly = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        var started = false
        defer { if !started { stop() } }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { connection.cancel(); return }
                self.accept(connection)
            }
        }
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                if case .ready = state { self?.ready = true }
                if case .failed = state { self?.stop() }
            }
        }
        listener.start(queue: .main)
        for _ in 0..<100 {
            try Task.checkCancellation()
            if closed { break }
            if ready, let port = listener.port,
               let url = URL(string: "http://127.0.0.1:\(port.rawValue)\(prefix)index.m3u8") {
                started = true
                return url
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw URLError(.cannotConnectToHost)
    }

    func stop() {
        guard !closed else { return }
        closed = true
        listener.cancel()
        for client in clients { finish(client) }
        resources.stop()
    }

    private func accept(_ connection: NWConnection) {
        // Ein FIN ist auch bei einer noch erwarteten Antwort zulässig.
        // Bei Platzmangel zuerst die älteste solche Anfrage verdrängen.
        if clients.count >= 8, let stale = clients.first(where: { $0.eof && $0.phase == .waiting }) {
            finish(stale)
        }
        guard clients.count < 8 else { connection.cancel(); return }
        let client = Client(connection)
        clients.append(client)
        connection.stateUpdateHandler = { [weak self, weak client] state in
            MainActor.assumeIsolated {
                guard let client else { return }
                switch state {
                case .failed, .cancelled: self?.finish(client)
                default: break
                }
            }
        }
        connection.start(queue: .main)
        receive(client, bytes: Data())
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self, weak client] in
            if let client { self?.finish(client) }
        }
    }

    private func finish(_ client: Client) {
        guard let index = clients.firstIndex(where: { $0 === client }) else { return }
        clients.remove(at: index)
        resources.cancel(ObjectIdentifier(client))
        client.connection.cancel()
    }

    private func receive(_ client: Client, bytes: Data) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 8192 - bytes.count) {
            [weak self, weak client] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self, let client else { return }
                guard error == nil, let data else { self.finish(client); return }
                let buffer = bytes + data
                guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                    if done || buffer.count >= 8192 { self.finish(client) }
                    else { self.receive(client, bytes: buffer) }
                    return
                }
                client.eof = done
                if !done { self.watchDisconnect(client) }
                self.respond(client, header: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            }
        }
    }

    private func watchDisconnect(_ client: Client) {
        // Genau ein GET/HEAD je Verbindung. Auch während FFmpeg arbeitet,
        // Resets sofort erkennen. Ein halber TCP-Schluss erlaubt noch Lesen.
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 1) {
            [weak self, weak client] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self, let client else { return }
                guard error == nil, done, data?.isEmpty != false else { self.finish(client); return }
                client.eof = true
                if client.phase == .sent { self.finish(client) }
            }
        }
    }

    private func respond(_ client: Client, header: String) {
        let lines = header.components(separatedBy: "\r\n")
        let fields = lines[0].split(separator: " ")
        guard fields.count == 3, ["GET", "HEAD"].contains(fields[0]), fields[1].hasPrefix(prefix),
              lines.contains(where: { $0.lowercased() == "host: 127.0.0.1:\(listener.port?.rawValue ?? 0)" })
        else { send(client, "404 Not Found"); return }
        let path = String(fields[1].dropFirst(prefix.count))
        resources.request(path, for: ObjectIdentifier(client)) { [weak self, weak client] result in
            guard let self, let client else { return }
            switch result {
            case .failure: send(client, "500 Internal Server Error")
            case .success(nil): send(client, "404 Not Found")
            case .success(let resource?):
                let count = resource.data.count
                var range = 0..<count
                var headers = "Content-Type: \(resource.type)\r\nAccept-Ranges: bytes\r\n"
                var status = "200 OK"
                if let request = lines.first(where: { $0.lowercased().hasPrefix("range: bytes=") }) {
                    guard let slice = Self.byteRange(String(request.dropFirst(13)), count: count) else {
                        send(client, "416 Range Not Satisfiable", headers: "Content-Range: bytes */\(count)\r\n")
                        return
                    }
                    range = slice
                    status = "206 Partial Content"
                    headers += "Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(count)\r\n"
                }
                send(client, status, headers: headers, length: range.count,
                     data: fields[0] == "GET" ? resource.data[range] : Data())
            }
        }
    }

    static func byteRange(_ value: String, count: Int) -> Range<Int>? {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, count > 0 else { return nil }
        if parts[0].isEmpty {
            guard let suffix = Int(parts[1]), suffix > 0 else { return nil }
            return max(0, count - suffix)..<count
        }
        guard let start = Int(parts[0]), (0..<count).contains(start) else { return nil }
        if parts[1].isEmpty { return start..<count }
        guard let last = Int(parts[1]), last >= start else { return nil }
        return start..<(min(count - 1, last) + 1)
    }

    private func send(_ client: Client, _ status: String, headers: String = "",
                      length: Int = 0, data: Data = Data()) {
        let head = "HTTP/1.1 \(status)\r\n\(headers)Content-Length: \(length)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        // Nach dem letzten Byte nur die Senderichtung schließen. Erst das EOF
        // der Gegenseite (oder die Frist) gibt die Verbindung vollständig frei.
        client.phase = .sending
        client.connection.send(content: Data(head.utf8) + data, contentContext: .finalMessage, isComplete: true,
                               completion: .contentProcessed { [weak self, weak client] error in
            MainActor.assumeIsolated {
                guard let self, let client else { return }
                client.phase = .sent
                if client.eof || error != nil { self.finish(client) }
            }
        })
    }
}
