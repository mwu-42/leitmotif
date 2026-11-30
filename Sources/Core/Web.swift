import Foundation
import Network

// Adapted from Oyl's PhoneServer.swift (the owner's own code): a request, a response and a small
// HTTP/1.1 server, one request a connection. Changed here: answers can wait (sending a message takes
// a moment), bodies can be large (attachments), and only the tailnet (or this Mac) may connect.

/// A request, as much HTTP as the PC page needs: the method, the path and its query, the headers
/// (named in lower case), and the body.
struct WebRequest: Equatable, Sendable {
    var method: String
    var path: String
    var query: [String: String] = [:]
    var headers: [String: String] = [:]
    var body = Data()

    /// The cookie named `name`, if it came.
    func cookie(_ name: String) -> String? {
        guard let cookies = headers["cookie"] else { return nil }
        for pair in cookies.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == name { return parts[1] }
        }
        return nil
    }

    /// The host it was sent to, without its port, in lower case.
    var host: String? {
        guard var host = headers["host"]?.lowercased() else { return nil }
        if host.hasPrefix("[") {
            host = String(host.dropFirst().prefix { $0 != "]" })
        } else if let colon = host.lastIndex(of: ":") {
            host = String(host[..<colon])
        }
        return host.hasSuffix(".") ? String(host.dropLast()) : host
    }

    enum Parsed: Equatable {
        case incomplete, bad, tooLarge
        /// The head's read (here, without its body), but the body's still coming.
        case waiting(WebRequest)
        case complete(WebRequest)
    }

    static let headLimit = 8192

    /// What's come in so far, read as a request if it's all there (its body no bigger than
    /// `bodyLimit`).
    static func parse(_ data: Data, bodyLimit: Int) -> Parsed {
        let end = Data("\r\n\r\n".utf8)
        let searched = data.prefix(headLimit + end.count)
        guard let split = searched.range(of: end) else { return data.count > headLimit ? .tooLarge : .incomplete }
        guard let head = String(data: data[data.startIndex..<split.lowerBound], encoding: .utf8) else { return .bad }
        var lines = head.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ")
        guard start.count == 3, start[2].hasPrefix("HTTP/1."), start[1].hasPrefix("/") else { return .bad }
        let target = start[1]
        var request = WebRequest(method: String(start[0]), path: String(target))
        if let mark = target.firstIndex(of: "?") {
            request.path = String(target[..<mark])
            for pair in target[target.index(after: mark)...].split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    .map { String($0).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? "" }
                guard let key = parts.first, !key.isEmpty else { continue }
                request.query[key] = parts.count > 1 ? parts[1] : ""
            }
        }
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .bad }
            request.headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] =
                line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        if request.headers["transfer-encoding"] != nil { return .bad }
        let length = request.headers["content-length"].map { Int($0) ?? -1 } ?? 0
        guard length >= 0 else { return .bad }
        guard length <= bodyLimit else { return .tooLarge }
        let bodyStart = split.upperBound
        guard data.endIndex - bodyStart >= length else { return .waiting(request) }
        request.body = Data(data[bodyStart..<bodyStart + length])
        return .complete(request)
    }
}

/// What goes back: a status, its content's type and the content, and any more headers.
struct WebResponse: Equatable, Sendable {
    var status: Int
    var type = "text/plain; charset=utf-8"
    var body = Data()
    var headers: [String: String] = [:]

    static func text(_ status: Int, _ text: String) -> WebResponse { WebResponse(status: status, body: Data(text.utf8)) }

    static func json(_ value: some Encodable, status: Int = 200) -> WebResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return WebResponse(status: status, type: "application/json", body: (try? encoder.encode(value)) ?? Data("{}".utf8))
    }

    private static let reasons = [200: "OK", 204: "No Content", 206: "Partial Content", 416: "Range Not Satisfiable", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden",
                                  404: "Not Found", 405: "Method Not Allowed", 413: "Content Too Large", 421: "Misdirected Request",
                                  429: "Too Many Requests", 500: "Internal Server Error", 502: "Bad Gateway", 503: "Service Unavailable"]

    /// As it's sent.
    var serialized: Data { head + body }

    /// Its status line and headers: kept off other pages (framed, or read by their scripts) and out of
    /// caches (unless it says otherwise).
    var head: Data {
        var head = "HTTP/1.1 \(status) \(Self.reasons[status] ?? "Status")\r\n"
        var all = ["Content-Type": type, "Content-Length": String(body.count), "Connection": "close", "Cache-Control": "no-store",
                   "X-Content-Type-Options": "nosniff", "X-Frame-Options": "DENY", "Referrer-Policy": "no-referrer"]
        if type.hasPrefix("text/html") {
            all["Content-Security-Policy"] = "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; img-src 'self' data:; "
                + "media-src 'self'; connect-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"
        }
        all.merge(headers) { $1 }
        for (name, value) in all.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value)\r\n" }
        return Data((head + "\r\n").utf8)
    }
}

/// The Mac's addresses on its tailnet, while Tailscale's running (from Oyl's PhoneNetwork).
enum Tailnet {
    /// The Mac's IPv4 address on its tailnet: on a tunnel (utun…), in Tailscale's range. Private:
    /// shown in the app's own window only, never logged or printed.
    static func address() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let item = entry.pointee
            guard String(cString: item.ifa_name).hasPrefix("utun"),
                  item.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                  let address = item.ifa_addr, Int32(address.pointee.sa_family) == AF_INET else { continue }
            let bytes = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) } }
            guard isTailnet(bytes) else { continue }
            return bytes.map(String.init).joined(separator: ".")
        }
        return nil
    }

    /// In the range Tailscale gives its devices: 100.64.0.0/10.
    static func isTailnet(_ bytes: [UInt8]) -> Bool { bytes.count == 4 && bytes[0] == 100 && bytes[1] & 0xC0 == 64 }

    /// A connection from the tailnet or from this Mac itself; nothing else.
    static func isAllowed(_ endpoint: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = endpoint else { return false }
        switch host {
        case let .ipv4(address): return address.isLoopback || isTailnet([UInt8](address.rawValue))
        case let .ipv6(address):
            if address.isLoopback { return true }
            return address.asIPv4.map { $0.isLoopback || isTailnet([UInt8]($0.rawValue)) } ?? false
        default: return false
        }
    }

    /// The Mac's name on its tailnet ("name.tailnet.ts.net") from `tailscale status --json`; nil if
    /// it isn't installed or running. Slow: off the main thread. Private, as the address is.
    static func dnsName() -> String? {
        let tools = ["/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/opt/homebrew/bin/tailscale", "/usr/local/bin/tailscale"]
        guard let tool = tools.first(where: FileManager.default.isExecutableFile(atPath:)) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["status", "--json"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let stuck = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: stuck)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stuck.cancel()
        guard process.terminationStatus == 0,
              let status = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], status["BackendState"] as? String == "Running",
              let me = status["Self"] as? [String: Any], var name = me["DNSName"] as? String, !name.isEmpty else { return nil }
        if name.hasSuffix(".") { name.removeLast() }
        return name.lowercased()
    }
}

/// The server: plain HTTP (the tailnet's tunnel is encrypted), one request a connection, listening
/// on one address only. A request's head is shown to `admit` before its body's read (so a body from
/// someone unpaired is never taken in), and each request's answered on the main actor by `respond`.
final class WebServer: @unchecked Sendable {
    enum Status: Equatable, Sendable {
        case starting, listening(UInt16), failed(String)
    }

    private let queue = DispatchQueue(label: "leitmotif web server")
    private var listener: NWListener?
    private var open = 0
    private var from: [String: Int] = [:]
    private let only: NWEndpoint.Host
    private let bodyLimit: Int
    private let patience: TimeInterval
    private let admit: @Sendable (WebRequest) -> WebResponse?
    private let respond: @MainActor (WebRequest) async -> WebResponse
    private let status: @MainActor (Status) -> Void

    static let mostOpen = 16
    /// From any one address: so one device can't take every place.
    static let mostFromOne = 6
    /// How long a connection has to send its request's head.
    static let headTime: TimeInterval = 15
    /// How long an answer may take (a send has its own, shorter, limits).
    static let answerTime: TimeInterval = 600

    /// `timeout` is how long a whole request (an upload, say) may take to come in.
    init(only: NWEndpoint.Host, bodyLimit: Int, timeout: TimeInterval, admit: @escaping @Sendable (WebRequest) -> WebResponse? = { _ in nil },
         respond: @escaping @MainActor (WebRequest) async -> WebResponse, status: @escaping @MainActor (Status) -> Void) {
        self.only = only
        self.bodyLimit = bodyLimit
        self.patience = timeout
        self.admit = admit
        self.respond = respond
        self.status = status
    }

    /// Listens on exactly `port` (Oyl and the owner are told it), or reports why it can't.
    func start(port: UInt16) {
        queue.async { self.listen(on: port) }
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
        }
    }

    private func report(_ status: Status) {
        Task { @MainActor in self.status(status) }
    }

    private func listen(on port: UInt16) {
        let parameters = NWParameters.tcp
        guard let number = NWEndpoint.Port(rawValue: port) else { return report(.failed("Couldn't listen")) }
        parameters.requiredLocalEndpoint = .hostPort(host: only, port: number)
        guard let listener = try? NWListener(using: parameters) else { return report(.failed("Couldn't listen")) }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self, let listener, self.listener === listener else { return }
            switch state {
            case .ready:
                self.report(.listening(listener.port?.rawValue ?? port))
            case let .failed(error):
                listener.cancel()
                self.listener = nil
                self.report(.failed(error.localizedDescription))
            case let .waiting(error):
                self.report(.failed(error.localizedDescription))
            default:
                break
            }
        }
        report(.starting)
        listener.start(queue: queue)
    }

    /// A connection's request so far, and how far it's got (a class, so a big upload isn't copied
    /// each time; touched on the server's queue only).
    private final class Received {
        var data = Data()
        var admitted = false
        var complete = false
    }

    private static func source(_ endpoint: NWEndpoint) -> String {
        if case let .hostPort(host, _) = endpoint { return "\(host)" }
        return "?"
    }

    private func serve(_ connection: NWConnection) {
        let source = Self.source(connection.endpoint)
        guard open < Self.mostOpen, from[source, default: 0] < Self.mostFromOne else { return connection.cancel() }
        open += 1
        from[source, default: 0] += 1
        let received = Received()
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard Tailnet.isAllowed(connection.endpoint) else { return connection.cancel() }
                self.receive(connection, received)
            case .failed:
                connection.cancel()
            case .cancelled:
                self.open -= 1
                self.from[source, default: 1] -= 1
                if self.from[source] == 0 { self.from[source] = nil }
            default:
                break
            }
        }
        connection.start(queue: queue)
        // The head soon; the whole request in time; and an answer, however long, not for ever.
        queue.asyncAfter(deadline: .now() + Self.headTime) { if !received.admitted { connection.cancel() } }
        queue.asyncAfter(deadline: .now() + patience) { if !received.complete { connection.cancel() } }
        queue.asyncAfter(deadline: .now() + patience + Self.answerTime) { connection.cancel() }
    }

    private func receive(_ connection: NWConnection, _ received: Received) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data { received.data.append(data) }
            let parsed = WebRequest.parse(received.data, bodyLimit: self.bodyLimit)
            switch parsed {
            case let .waiting(head), let .complete(head):
                if !received.admitted {
                    received.admitted = true
                    if let refused = self.admit(head) { return self.send(refused, on: connection) }
                }
            default:
                break
            }
            switch parsed {
            case .incomplete, .waiting:
                if isComplete || error != nil { connection.cancel() } else { self.receive(connection, received) }
            case .bad:
                self.send(.text(400, "Bad request"), on: connection)
            case .tooLarge:
                self.send(.text(413, "Too large"), on: connection)
            case let .complete(request):
                received.complete = true
                received.data = Data()
                Task { @MainActor in
                    let response = await self.respond(request)
                    self.queue.async { self.send(response, on: connection) }
                }
            }
        }
    }

    private func send(_ response: WebResponse, on connection: NWConnection) {
        connection.send(content: response.head, completion: .idempotent)
        connection.send(content: response.body, completion: .contentProcessed { _ in connection.cancel() })
    }
}
