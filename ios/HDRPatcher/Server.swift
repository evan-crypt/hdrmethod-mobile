import Foundation
import Network
import UniformTypeIdentifiers

// Loopback HTTP server for the engine.
// WebKit only enables cross-origin isolation (and SharedArrayBuffer) for
// HTTP origins, so the engine can't be served from a custom scheme.
final class Server: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.hdrpatcher.server")
    private let lock = NSLock()
    private let token = UUID().uuidString.lowercased()
    private let root = Bundle.main.resourceURL!.appendingPathComponent("www", isDirectory: true).standardizedFileURL
    private var listener: NWListener?
    private var current: URL?

    var input: URL? {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    var alive: Bool { listener?.state == .ready }

    func start(_ ready: @escaping @MainActor (URL) -> Void) {
        listener?.cancel()
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        guard let listener = try? NWListener(using: params) else { return }
        let token = token
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.stateUpdateHandler = { [weak listener] state in
            guard case .ready = state, let port = listener?.port else { return }
            let url = URL(string: "http://127.0.0.1:\(port.rawValue)/\(token)/")!
            DispatchQueue.main.async { MainActor.assumeIsolated { ready(url) } }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.respond(connection, String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            } else if done || error != nil || buffer.count > 65536 {
                connection.cancel()
            } else {
                self.read(connection, buffer)
            }
        }
    }

    private func respond(_ connection: NWConnection, _ head: String) {
        let line = head.components(separatedBy: "\r\n").first ?? ""
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" || parts[0] == "HEAD" else {
            return reply(connection, status: "405 Method Not Allowed")
        }
        let raw = String(parts[1].split(separator: "?", maxSplits: 1).first ?? "")
        let path = raw.removingPercentEncoding ?? raw
        let prefix = "/\(token)/"
        guard path.hasPrefix(prefix) else { return reply(connection, status: "404 Not Found") }
        let relative = String(path.dropFirst(prefix.count))

        let file: URL?
        if relative.hasPrefix("input/") {
            file = input
        } else {
            let candidate = root.appendingPathComponent(relative.isEmpty ? "engine.html" : relative).standardizedFileURL
            file = candidate.path.hasPrefix(root.path + "/") ? candidate : nil
        }
        guard let file,
              let handle = try? FileHandle(forReadingFrom: file),
              let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber else {
            return reply(connection, status: "404 Not Found")
        }

        let header = [
            "HTTP/1.1 200 OK",
            "Content-Type: \(mime(file))",
            "Content-Length: \(size.int64Value)",
            "Cross-Origin-Opener-Policy: same-origin",
            "Cross-Origin-Embedder-Policy: require-corp",
            "Cross-Origin-Resource-Policy: same-origin",
            "Cache-Control: no-store",
            "Connection: close",
            "", "",
        ].joined(separator: "\r\n")
        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            guard error == nil, parts[0] == "GET", let self else {
                try? handle.close()
                return self?.finish(connection) ?? connection.cancel()
            }
            self.stream(connection, handle)
        })
    }

    private func stream(_ connection: NWConnection, _ handle: FileHandle) {
        let chunk = (try? handle.read(upToCount: 1 << 20)) ?? nil
        guard let chunk, !chunk.isEmpty else {
            try? handle.close()
            return finish(connection)
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            if error != nil {
                try? handle.close()
                connection.cancel()
            } else {
                self?.stream(connection, handle)
            }
        })
    }

    private func reply(_ connection: NWConnection, status: String) {
        let text = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(text.utf8), completion: .contentProcessed { [weak self] _ in
            self?.finish(connection) ?? connection.cancel()
        })
    }

    private func finish(_ connection: NWConnection) {
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func mime(_ file: URL) -> String {
        switch file.pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "wasm": return "application/wasm"
        case "json": return "application/json"
        default: return UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        }
    }
}
