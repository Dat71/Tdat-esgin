import Foundation
import Network
import Security
import Darwin

/// Loopback-only TLS server. No public server receives IPA files or signing keys.
// All mutable state is confined to queue. Public methods enqueue their changes.
final class LocalInstaller: @unchecked Sendable {
    private let queue = DispatchQueue(label: "vn.tdat.sign.https")
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var token = ""
    private var manifest = Data()
    private var ipa: URL?

    static func validateHost(_ host: String) throws {
        guard host.range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil else {
            throw SignError("Tên miền HTTPS không hợp lệ; chỉ nhập tên miền, không kèm https:// hoặc cổng.")
        }
        // Resolve before starting and require every address to be loopback.
        // The listener itself is bound only to 127.0.0.1.
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var head: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &head) == 0, let first = head else {
            throw SignError("Không phân giải được tên miền HTTPS.")
        }
        defer { freeaddrinfo(first) }
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let entry = cursor {
            let address = UnsafeRawPointer(entry.pointee.ai_addr).assumingMemoryBound(to: sockaddr_in.self).pointee
            guard UInt32(bigEndian: address.sin_addr.s_addr) >> 24 == 127 else {
                throw SignError("Tên miền HTTPS phải trỏ về 127.0.0.1 trên chính iPhone.")
            }
            cursor = entry.pointee.ai_next
        }
    }

    func start(app: SignedApp, file: URL, tls: TLSIdentity) async throws -> URL {
        try Self.validateHost(tls.host)
        let identity = try Vault.identity(p12: tls.p12, password: tls.password)
        guard let localIdentity = sec_identity_create(identity) else { throw SignError("Không dùng được chứng chỉ HTTPS.") }
        let options = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(options.securityProtocolOptions, localIdentity)
        sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
        let parameters = NWParameters(tls: options, tcp: NWProtocolTCP.Options())
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let server = try NWListener(using: parameters)
        let sessionToken = UUID().uuidString
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.stopOnQueue()
                self.token = sessionToken
                self.ipa = file
                self.listener = server
                var completed = false
                server.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        guard !completed, let port = server.port else { return }
                        completed = true
                        let base = URL(string: "https://\(tls.host):\(port.rawValue)/\(sessionToken)/")!
                        do {
                            self.manifest = try PropertyListSerialization.data(fromPropertyList: [
                                "items": [[
                                    "assets": [["kind": "software-package", "url": base.appendingPathComponent("app.ipa").absoluteString]],
                                    "metadata": ["bundle-identifier": app.bundleID, "bundle-version": app.version,
                                                 "kind": "software", "title": app.name]
                                ]]
                            ], format: .xml, options: 0)
                            continuation.resume(returning: base)
                        } catch { self.stopOnQueue(); continuation.resume(throwing: error) }
                    case .failed(let error):
                        if !completed { completed = true; continuation.resume(throwing: error) }
                        self.stopOnQueue()
                    case .cancelled:
                        if !completed { completed = true; continuation.resume(throwing: SignError("Máy chủ đã dừng.")) }
                    default: break
                    }
                }
                server.newConnectionHandler = { connection in
                    guard self.connections.count < 8 else { connection.cancel(); return }
                    let id = UUID()
                    self.connections[id] = connection
                    connection.stateUpdateHandler = { state in
                        if case .failed = state { self.close(connection, id: id) }
                        if case .cancelled = state { self.connections.removeValue(forKey: id) }
                    }
                    connection.start(queue: self.queue)
                    self.receive(connection, id: id, buffer: Data())
                    self.queue.asyncAfter(deadline: .now() + 120) { self.close(connection, id: id) }
                }
                server.start(queue: self.queue)
                self.queue.asyncAfter(deadline: .now() + 10) {
                    if !completed {
                        completed = true
                        self.stopOnQueue()
                        continuation.resume(throwing: SignError("Quá thời gian mở máy chủ nội bộ."))
                    }
                }
            }
        }
    }

    func stop() { queue.async { self.stopOnQueue() } }
    private func stopOnQueue() {
        listener?.cancel(); listener = nil
        let active = Array(connections.values)
        connections.removeAll()
        active.forEach { $0.cancel() }
        ipa = nil; manifest = Data(); token = ""
    }
    private func close(_ connection: NWConnection, id: UUID) {
        connection.cancel(); connections.removeValue(forKey: id)
    }

    private func receive(_ connection: NWConnection, id: UUID, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, done, error in
            var request = buffer
            if let data { request.append(data) }
            guard error == nil, request.count <= 16_384 else { self.close(connection, id: id); return }
            if request.range(of: Data("\r\n\r\n".utf8)) != nil {
                self.respond(connection, id: id, request: request)
            } else if done { self.close(connection, id: id) }
            else { self.receive(connection, id: id, buffer: request) }
        }
    }

    private func respond(_ connection: NWConnection, id: UUID, request: Data) {
        let lines = String(decoding: request, as: UTF8.self).components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count == 3, parts[0] == "GET" || parts[0] == "HEAD" else {
            send(connection, id: id, status: "405 Method Not Allowed", body: Data()); return
        }
        let headOnly = parts[0] == "HEAD"
        let path = String(parts[1])
        if path == "/\(token)/health" {
            send(connection, id: id, status: "200 OK", body: Data(token.utf8), headOnly: headOnly)
        } else if path == "/\(token)/manifest.plist" {
            send(connection, id: id, status: "200 OK", type: "application/xml", body: manifest, headOnly: headOnly)
        } else if path == "/\(token)/app.ipa", let ipa {
            do {
                let file = try FileHandle(forReadingFrom: ipa)
                let size = try file.seekToEnd()
                try file.seek(toOffset: 0)
                let header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(size)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
                connection.send(content: Data(header.utf8), completion: .contentProcessed { error in
                    if error != nil || headOnly { try? file.close(); self.close(connection, id: id) }
                    else { self.stream(file, connection: connection, id: id) }
                })
            } catch { send(connection, id: id, status: "500 Internal Server Error", body: Data()) }
        } else { send(connection, id: id, status: "404 Not Found", body: Data()) }
    }
    private func stream(_ file: FileHandle, connection: NWConnection, id: UUID) {
        do {
            guard let chunk = try file.read(upToCount: 256 * 1024), !chunk.isEmpty else {
                try? file.close(); close(connection, id: id); return
            }
            connection.send(content: chunk, completion: .contentProcessed { error in
                if error != nil { try? file.close(); self.close(connection, id: id) }
                else { self.stream(file, connection: connection, id: id) }
            })
        } catch { try? file.close(); close(connection, id: id) }
    }
    private func send(_ connection: NWConnection, id: UUID, status: String,
                      type: String = "text/plain", body: Data, headOnly: Bool = false) {
        var response = Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n".utf8)
        if !headOnly { response.append(body) }
        connection.send(content: response, completion: .contentProcessed { _ in self.close(connection, id: id) })
    }
}
