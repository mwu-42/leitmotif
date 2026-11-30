import Foundation

/// What the PC page needs from the app. Only chats on a cluster are reachable.
@MainActor
protocol WebBackend: AnyObject {
    /// The clusters and their chats, as Oyl's snapshot has them.
    var snapshot: Snapshot { get }
    /// A chat on one of the clusters.
    func clusterChat(_ id: String) -> Chat?
    /// A chat's messages, before the cursor a page gave (nil: the newest).
    func messages(of chat: Chat, before: String?) async -> (messages: [MessageItem], more: Bool, cursor: String?)?
    /// An attachment's file (or the part of it `range` asks for), if it was sent in one of the clusters' chats.
    func attachment(_ id: Int64, range: String?) async -> WebResponse
    func send(text: String, to chat: Chat) async -> SendError?
    func send(file: Data, named: String, to chat: Chat) async -> SendError?
}

/// A code being shown to pair a browser with: till when, how many wrong tries it's had, and the
/// browser it's paired, if it has.
struct Pairing: Equatable, Sendable {
    var code: String
    var until: Date
    var tries = 0
    var paired: String?

    static let lasts: TimeInterval = 5 * 60
    static let mostTries = 5
}

/// Who may use the PC page, and its routes. A browser is paired once, with six digits the Mac shows
/// for five minutes (five tries), and keeps a long key as a cookie; the Mac keeps only its hash.
@MainActor
final class WebAccess {
    nonisolated static let cookie = "leitmotif"
    /// The most a request's body can be: an attachment sent from the PC.
    nonisolated static let bodyLimit = 100 << 20

    private(set) var pairing: Pairing? {
        didSet { if pairing != oldValue { pairingChanged(pairing) } }
    }
    private(set) var browsers: [Browser] {
        didSet { gate.set(hosts: hosts, keys: Set(browsers.map(\.hash))) }
    }
    /// The names a request may be sent to (the Mac's tailnet address and name), so a page elsewhere
    /// can't reach this one by a name of its own (DNS rebinding).
    var hosts: Set<String> = [] {
        didSet { gate.set(hosts: hosts, keys: Set(browsers.map(\.hash))) }
    }
    /// Told when the paired browsers change, to keep them.
    var changed: ([Browser]) -> Void = { _ in }
    /// Told when the pairing changes: a code made, tried wrongly, used, or stopped.
    var pairingChanged: (Pairing?) -> Void = { _ in }
    /// The hosts and keys, for judging a request's head on the server's own queue.
    nonisolated let gate = Gate()

    init(browsers: [Browser]) {
        self.browsers = browsers
        gate.set(hosts: hosts, keys: Set(browsers.map(\.hash)))
    }

    /// A new code, shown for five minutes.
    @discardableResult
    func startPairing(at now: Date = Date(), code: String? = nil) -> Pairing {
        let digits = code ?? String(format: "%06d", Int.random(in: 0..<1_000_000))
        let made = Pairing(code: digits, until: now.addingTimeInterval(Pairing.lasts))
        pairing = made
        return made
    }

    func stopPairing() { pairing = nil }

    func forgetBrowsers() {
        browsers = []
        changed(browsers)
    }

    /// What may be sent here, as the server's queue sees it (kept in step with `hosts` and `browsers`).
    final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var hosts: Set<String> = []
        private var keys: Set<String> = []

        func set(hosts: Set<String>, keys: Set<String>) { lock.withLock { (self.hosts, self.keys) = (hosts, keys) } }

        /// A request's head judged before its body is read: to another name, turned away; a body bigger
        /// than a few kilobytes, only a paired browser's file to send. Nil to read on.
        func admit(_ head: WebRequest) -> WebResponse? {
            let (hosts, keys) = lock.withLock { (self.hosts, self.keys) }
            guard let host = head.host, hosts.contains(host) else { return .text(421, "Not here") }
            let length = head.headers["content-length"].flatMap { Int($0) } ?? 0
            guard length > WebAccess.smallBody else { return nil }
            guard head.method == "POST", head.path == "/api/send-file" else { return .text(413, "Too large") }
            guard let key = head.cookie(WebAccess.cookie), keys.contains(Ids.sha256(key)) else { return .json(["error": "unpaired"], status: 401) }
            return nil
        }
    }

    /// The most a request other than a paired browser's file may carry.
    nonisolated static let smallBody = 64 << 10

    func handle(_ request: WebRequest, backend: WebBackend, at now: Date = Date()) async -> WebResponse {
        guard let host = request.host, hosts.contains(host) else { return .text(421, "Not here") }
        let post = request.method == "POST"
        // A page elsewhere can't send this header without asking first (and it's never let).
        if post, request.headers["x-leitmotif"] != "1" { return .text(403, "Forbidden") }
        switch (request.method, request.path) {
        case ("GET", "/"):
            return WebResponse(status: 200, type: "text/html; charset=utf-8", body: Data(Page.html.utf8))
        case ("GET", "/app.js"):
            return WebResponse(status: 200, type: "text/javascript; charset=utf-8", body: Data(Page.script.replacingOccurrences(of: "__PAGE__", with: Page.version).utf8))
        case ("POST", "/api/pair"):
            let code = (try? JSONSerialization.jsonObject(with: request.body) as? [String: Any])?["code"] as? String
            guard let key = pair(code: code, from: request.headers["user-agent"], at: now) else {
                let why: String
                if let pairing, pairing.paired == nil, pairing.tries < Pairing.mostTries, now < pairing.until { why = "That's not the code" }
                else if pairing == nil { why = "Nothing's being paired: choose Pair a browser on the Mac first" }
                else { why = "That code's used up: make a new one on the Mac" }
                return .json(["error": why], status: 403)
            }
            var response = WebResponse.json(["paired": true])
            response.headers["Set-Cookie"] = "\(Self.cookie)=\(key); Path=/; Max-Age=31536000; HttpOnly; SameSite=Strict"
            return response
        default:
            break
        }
        guard request.path.hasPrefix("/api/") else { return .text(404, "Not found") }
        guard known(request, at: now) else { return .json(["error": "unpaired"], status: 401) }
        let chat = request.query["chat"].flatMap(backend.clusterChat)
        switch (request.method, request.path) {
        case ("GET", "/api/state"):
            // The clusters, as Oyl's snapshot has them; "boards" too, for a page loaded before they were
            // renamed; and which page this is, so one left open across a new build loads the new one.
            struct State: Encodable {
                let snapshot: Snapshot
                enum Key: CodingKey { case boards }
                func encode(to encoder: Encoder) throws {
                    try snapshot.encode(to: encoder)
                    var more = encoder.container(keyedBy: Key.self)
                    try more.encode(snapshot.clusters, forKey: .boards)
                }
            }
            var state = WebResponse.json(State(snapshot: backend.snapshot))
            state.headers["X-Leitmotif-Page"] = Page.version
            return state
        case ("GET", "/api/messages"):
            guard let chat else { return Self.noChat }
            guard let page = await backend.messages(of: chat, before: request.query["before"]) else { return .json(["error": "Can't read Messages"], status: 503) }
            struct Page: Encodable { let messages: [MessageItem]; let more: Bool; let cursor: String? }
            return .json(Page(messages: page.messages, more: page.more, cursor: page.cursor))
        case ("GET", "/api/attachment"):
            guard let id = request.query["id"].flatMap({ Int64($0) }) else { return .text(400, "Which attachment?") }
            return await backend.attachment(id, range: request.headers["range"])
        case ("POST", "/api/send"):
            guard let chat else { return Self.noChat }
            let text = ((try? JSONSerialization.jsonObject(with: request.body) as? [String: Any])?["text"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return .json(["error": "Nothing to send"], status: 400) }
            if let error = await backend.send(text: text, to: chat) { return .json(["error": error.description], status: 502) }
            return .json(["sent": true])
        case ("POST", "/api/send-file"):
            guard let chat else { return Self.noChat }
            guard !request.body.isEmpty else { return .json(["error": "The file's empty"], status: 400) }
            let name = request.query["name"].map(Attachments.safeName) ?? "attachment"
            if let error = await backend.send(file: request.body, named: name, to: chat) { return .json(["error": error.description], status: 502) }
            return .json(["sent": true])
        default:
            return .text(post ? 404 : 405, "Not found")
        }
    }

    private static let noChat = WebResponse.json(["error": "No such chat in your clusters"], status: 404)

    /// The request carries a paired browser's key: and that browser's been seen now.
    private func known(_ request: WebRequest, at now: Date) -> Bool {
        guard let key = request.cookie(Self.cookie), key.count >= 32 else { return false }
        let hash = Ids.sha256(key)
        guard let index = browsers.firstIndex(where: { matches($0.hash, hash) }) else { return false }
        // Seen: kept at most hourly, so a poll every few seconds isn't a write every few seconds.
        if now.timeIntervalSince(browsers[index].seen) > 3600 {
            browsers[index].seen = now
            changed(browsers)
        }
        return true
    }

    /// `code` tried, from a browser that says it's `agent`: its new key if it's right.
    private func pair(code: String?, from agent: String?, at now: Date) -> String? {
        guard var pairing, pairing.paired == nil, pairing.tries < Pairing.mostTries, now < pairing.until, let code else { return nil }
        guard matches(code.filter(\.isNumber), pairing.code) else {
            pairing.tries += 1
            self.pairing = pairing
            return nil
        }
        let key = Ids.random(32)
        let name = Self.browserName(agent)
        pairing.paired = name
        self.pairing = pairing
        browsers.append(Browser(hash: Ids.sha256(key), name: name, paired: now, seen: now))
        changed(browsers)
        return key
    }

    /// Every character looked at, whatever the first wrong one.
    private func matches(_ given: String, _ wanted: String) -> Bool {
        let a = Array(given.utf8), b = Array(wanted.utf8)
        guard a.count == b.count, !b.isEmpty else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    /// "Edge on Windows", from what a browser says it is.
    static func browserName(_ agent: String?) -> String {
        guard let agent else { return "A browser" }
        let browser = agent.contains("Edg/") ? "Edge" : agent.contains("Firefox/") ? "Firefox" : agent.contains("Chrome/") ? "Chrome"
            : agent.contains("Safari/") ? "Safari" : "A browser"
        let system = agent.contains("Windows") ? "Windows" : agent.contains("Mac OS X") ? "a Mac" : agent.contains("Android") ? "Android"
            : agent.contains("iPhone") ? "an iPhone" : agent.contains("Linux") ? "Linux" : nil
        return system.map { browser + " on " + $0 } ?? browser
    }
}
