import Foundation
import Network

/// One local audio file the iPhone can serve to the paired Watch.
struct WatchAudioSource: Sendable {
    let url: URL

    var contentType: String {
        switch url.pathExtension.lowercased() {
        case "m4a", "mp4", "aac": return "audio/mp4"
        case "mp3": return "audio/mpeg"
        case "wav", "wave": return "audio/wav"
        case "aif", "aiff": return "audio/aiff"
        case "flac": return "audio/flac"
        case "caf": return "audio/x-caf"
        default: return "application/octet-stream"
        }
    }
}

/// Small local HTTP server on the iPhone. The Watch streams downloaded audio
/// from it over the local Wi-Fi connection, so playback needs no internet.
final class WatchAudioServer: @unchecked Sendable {
    static let shared = WatchAudioServer()

    private let queue = DispatchQueue(label: "com.listenify.watch-audio-server", qos: .userInitiated)
    private let lock = NSLock()
    private var listener: NWListener?
    private var port: UInt16?
    private var isReady = false
    private let token = UUID().uuidString
    private var provider: (@Sendable (String) async -> WatchAudioSource?)?

    private init() {}

    func start(provider: @escaping @Sendable (String) async -> WatchAudioSource?) {
        lock.lock()
        self.provider = provider
        let alreadyStarted = listener != nil
        lock.unlock()
        guard !alreadyStarted else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = true
            let newListener = try NWListener(using: parameters, on: .any)
            newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                guard let self else { return }
                switch state {
                case .ready:
                    let value = newListener?.port?.rawValue ?? 0
                    self.lock.lock()
                    self.port = value
                    self.isReady = value > 0
                    self.lock.unlock()
                case .failed, .cancelled:
                    self.lock.lock()
                    self.isReady = false
                    self.lock.unlock()
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            lock.lock()
            listener = newListener
            lock.unlock()
            newListener.start(queue: queue)
        } catch {
            lock.lock()
            isReady = false
            lock.unlock()
        }
    }

    func waitUntilReady(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if ready { return true }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return ready
    }

    func streamURL(forSong songID: String) -> URL? {
        lock.lock()
        let ready = isReady
        let port = self.port
        lock.unlock()
        guard ready, let port, port > 0,
              let host = Self.localIPv4Address(),
              let encoded = songID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = Int(port)
        components.path = "/audio/\(token)/\(encoded)"
        return components.url
    }

    // MARK: Connections

    private var ready: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isReady
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(on: connection, buffer: Data())
    }

    private func receiveRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            if error != nil || isComplete && data == nil {
                connection.cancel()
                return
            }
            var next = buffer
            if let data { next.append(data) }
            if next.count > 32_768 {
                self.sendStatus(413, on: connection)
                return
            }
            if let range = next.range(of: Data([13, 10, 13, 10])) {
                let head = next.subdata(in: next.startIndex..<range.lowerBound)
                self.handleRequest(String(decoding: head, as: UTF8.self), on: connection)
            } else {
                self.receiveRequest(on: connection, buffer: next)
            }
        }
    }

    private func handleRequest(_ request: String, on connection: NWConnection) {
        let lines = request.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendStatus(400, on: connection)
            return
        }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            sendStatus(400, on: connection)
            return
        }
        let method = String(parts[0]).uppercased()
        guard method == "GET" || method == "HEAD" else {
            sendStatus(405, on: connection)
            return
        }
        let rawPath = String(parts[1]).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? String(parts[1])
        let segments = rawPath.split(separator: "/").map(String.init)
        guard segments.count == 3, segments[0] == "audio", segments[1] == token,
              let songID = segments[2].removingPercentEncoding, !songID.isEmpty else {
            sendStatus(404, on: connection)
            return
        }
        var rangeStart: UInt64?
        var rangeEnd: UInt64?
        for line in lines.dropFirst() {
            let lower = line.lowercased()
            guard lower.hasPrefix("range:") else { continue }
            let value = line.dropFirst("range:".count).trimmingCharacters(in: .whitespaces)
            guard value.lowercased().hasPrefix("bytes=") else { continue }
            let spec = value.dropFirst("bytes=".count).split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            guard spec.count == 2 else { continue }
            rangeStart = UInt64(spec[0])
            rangeEnd = spec[1].isEmpty ? nil : UInt64(spec[1])
        }
        lock.lock()
        let resolve = provider
        lock.unlock()
        guard let resolve else {
            sendStatus(404, on: connection)
            return
        }
        Task { [weak self] in
            guard let source = await resolve(songID) else {
                self?.sendStatus(404, on: connection)
                return
            }
            self?.serve(source, method: method, rangeStart: rangeStart, rangeEnd: rangeEnd, on: connection)
        }
    }

    private func serve(_ source: WatchAudioSource, method: String, rangeStart: UInt64?, rangeEnd: UInt64?, on connection: NWConnection) {
        let total: UInt64
        do {
            let values = try source.url.resourceValues(forKeys: [.fileSizeKey])
            total = UInt64(max(0, values.fileSize ?? 0))
        } catch {
            sendStatus(404, on: connection)
            return
        }
        guard total > 0 else {
            sendStatus(404, on: connection)
            return
        }
        var start: UInt64 = 0
        var end: UInt64 = total - 1
        var partial = false
        if let requestedStart = rangeStart {
            start = requestedStart
            if let requestedEnd = rangeEnd { end = min(requestedEnd, total - 1) }
            partial = true
            guard start < total, start <= end else {
                sendStatus(416, on: connection, extraHeaders: ["Content-Range": "bytes */\(total)"])
                return
            }
        }
        let length = end - start + 1
        let sendStart = start
        let sendEnd = end
        var header = partial ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n"
        header += "Content-Type: \(source.contentType)\r\n"
        header += "Accept-Ranges: bytes\r\n"
        header += "Content-Length: \(length)\r\n"
        if partial { header += "Content-Range: bytes \(start)-\(end)/\(total)\r\n" }
        header += "Cache-Control: no-store\r\n"
        header += "Connection: close\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            guard error == nil else { connection.cancel(); return }
            if method == "HEAD" {
                connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
                return
            }
            guard let handle = try? FileHandle(forReadingFrom: source.url) else {
                connection.cancel()
                return
            }
            self?.sendChunk(handle: handle, offset: sendStart, end: sendEnd, on: connection)
        })
    }

    private func sendChunk(handle: FileHandle, offset: UInt64, end: UInt64, on connection: NWConnection) {
        let remaining = end - offset + 1
        let length = Int(min(UInt64(128 * 1024), remaining))
        do {
            try handle.seek(toOffset: offset)
            guard let data = try handle.read(upToCount: length), !data.isEmpty else {
                try? handle.close()
                connection.cancel()
                return
            }
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                if error != nil {
                    try? handle.close()
                    connection.cancel()
                    return
                }
                let next = offset + UInt64(data.count)
                if next > end {
                    try? handle.close()
                    connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
                } else {
                    self?.sendChunk(handle: handle, offset: next, end: end, on: connection)
                }
            })
        } catch {
            try? handle.close()
            connection.cancel()
        }
    }

    private func sendStatus(_ code: Int, on connection: NWConnection, extraHeaders: [String: String] = [:]) {
        let reason: String
        switch code {
        case 400: reason = "Bad Request"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        case 413: reason = "Payload Too Large"
        case 416: reason = "Range Not Satisfiable"
        default: reason = "Error"
        }
        var response = "HTTP/1.1 \(code) \(reason)\r\nContent-Length: 0\r\nConnection: close\r\n"
        for (key, value) in extraHeaders { response += "\(key): \(value)\r\n" }
        response += "\r\n"
        connection.send(content: Data(response.utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }

    // MARK: Address

    private static func localIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var fallback: String?
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let address = current.pointee.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let name = String(cString: current.pointee.ifa_name)
            if name.hasPrefix("awdl") || name.hasPrefix("llw") || name.hasPrefix("pdp_ip") || name.hasPrefix("utun") { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if name == "en0" { return ip }
            if fallback == nil { fallback = ip }
        }
        return fallback
    }
}
