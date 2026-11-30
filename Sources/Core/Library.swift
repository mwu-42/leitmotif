import Combine
import Foundation
import os

/// Whether Messages' database could be read when last tried.
enum ReadState: Equatable, Sendable {
    case unknown, readable, notPermitted, unexpected(String)
}

/// leitmotif's model: the owner's boards (kept in leitmotif.json), Messages' chats (read from chat.db
/// whenever it changes), sending, and what the PC page and Oyl see. The app's window and panel show it;
/// the tests drive it on a synthetic database.
@MainActor
final class Library: ObservableObject, WebBackend {
    @Published private(set) var store: StoreFile
    /// Every chat, the most recently active first.
    @Published private(set) var chats: [Chat] = []
    @Published private(set) var state: ReadState = .unknown
    /// People's names, once Contacts is allowed.
    var names: Names = .none {
        didSet { if names != oldValue { refresh(force: true) } }
    }

    let storeURL: URL
    let snapshotURL: URL
    let reader: MessagesReader
    let runner: ScriptRunner
    /// Where files to send are put first.
    let outgoing: URL
    private(set) var snapshot: Snapshot

    private var byID: [String: Chat] = [:]
    private var signature: [Int64]?
    private var reading = false
    private var readAgain = false
    private static let log = Logger(subsystem: "local.leitmotif", category: "library")

    init(storeURL: URL = Paths.store, snapshotURL: URL = Paths.snapshot, chatDB: URL = Paths.chatDB, runner: ScriptRunner,
         outgoing: URL = Sender.outgoing) {
        let store = StoreFile.loadOrCreate(at: storeURL)
        self.store = store
        self.storeURL = storeURL
        self.snapshotURL = snapshotURL
        self.reader = MessagesReader(url: chatDB, salt: store.salt)
        self.runner = runner
        self.outgoing = outgoing
        self.snapshot = Snapshot.read(snapshotURL) ?? Snapshot(updated: 0, readable: false, boards: [])
        if !FileManager.default.fileExists(atPath: storeURL.path) { save() }
    }

    var readable: Bool { state == .readable }

    func chat(_ id: String) -> Chat? { byID[id] }

    // MARK: Reading

    /// Reads Messages again if it's changed (or `force`), off the main thread; one read at a time.
    func refresh(force: Bool = false) {
        let now = MessagesReader.signature(of: reader.url)
        guard force || now == nil || now != signature || state != .readable else { return }
        if reading {
            readAgain = true
            return
        }
        reading = true
        let reader = self.reader, names = self.names
        Task.detached(priority: .utility) {
            let result = Result { () throws(ReadError) -> [Chat] in try reader.chats(names: names) }
            await MainActor.run { self.take(result, signature: now) }
        }
    }

    /// Reads Messages now, and waits for it (for tests and the command line).
    func reload() async {
        let reader = self.reader, names = self.names
        let result = await Task.detached { Result { () throws(ReadError) -> [Chat] in try reader.chats(names: names) } }.value
        reading = true
        take(result, signature: MessagesReader.signature(of: reader.url))
    }

    private func take(_ result: Result<[Chat], ReadError>, signature: [Int64]?) {
        reading = false
        switch result {
        case let .success(found):
            self.signature = signature
            if state != .readable { Self.log.notice("Messages read: \(found.count, privacy: .public) chats") }
            state = .readable
            if found != chats {
                chats = found
                byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            }
        case let .failure(error):
            // Kept as last read, so a moment's trouble doesn't empty the boards.
            let next: ReadState
            switch error {
            case .notPermitted: next = .notPermitted
            case let .unexpected(why): next = .unexpected(why)
            }
            if next != state {
                if case let .unexpected(why) = next { Self.log.error("Couldn't read Messages: \(why, privacy: .public)") }
                else { Self.log.notice("Can't read Messages: no Full Disk Access") }
            }
            state = next
        }
        writeSnapshot()
        if readAgain {
            readAgain = false
            refresh(force: true)
        }
    }

    private func writeSnapshot() {
        let made = Snapshot.make(boards: store.boards, chats: byID, readable: readable, now: Date())
        guard !made.sameContents(as: snapshot) || !FileManager.default.fileExists(atPath: snapshotURL.path) else { return }
        snapshot = made
        do {
            try made.write(to: snapshotURL)
        } catch {
            Self.log.error("Couldn't write the boards' snapshot: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Boards

    private func change(_ edit: (inout StoreFile) -> Void) {
        var next = store
        edit(&next)
        guard next != store else { return }
        store = next
        save()
        writeSnapshot()
    }

    private func save() {
        do {
            try store.save(to: storeURL)
        } catch {
            Self.log.error("Couldn't save the boards: \(error.localizedDescription, privacy: .public)")
        }
    }

    @discardableResult
    func addBoard(named name: String) -> String {
        let id = Ids.board()
        let name = Self.cleanName(name, or: "Board \(store.boards.count + 1)")
        change { $0.boards.append(Board(id: id, name: name, chats: [])) }
        return id
    }

    func rename(board id: String, to name: String) {
        let name = Self.cleanName(name, or: "")
        guard !name.isEmpty else { return }
        change { store in
            if let i = store.boards.firstIndex(where: { $0.id == id }) { store.boards[i].name = name }
        }
    }

    func delete(board id: String) {
        change { $0.boards.removeAll { $0.id == id } }
    }

    /// Moves a board to `index` among the boards.
    func move(board id: String, to index: Int) {
        change { store in
            guard let from = store.boards.firstIndex(where: { $0.id == id }) else { return }
            let board = store.boards.remove(at: from)
            store.boards.insert(board, at: max(0, min(index, store.boards.count)))
        }
    }

    /// Puts `chat` on the board (at the end, or at `index`), once.
    func add(chat: String, to board: String, at index: Int? = nil) {
        change { store in
            guard let i = store.boards.firstIndex(where: { $0.id == board }) else { return }
            store.boards[i].chats.removeAll { $0 == chat }
            let place = index.map { max(0, min($0, store.boards[i].chats.count)) } ?? store.boards[i].chats.count
            store.boards[i].chats.insert(chat, at: place)
        }
    }

    func remove(chat: String, from board: String) {
        change { store in
            guard let i = store.boards.firstIndex(where: { $0.id == board }) else { return }
            store.boards[i].chats.removeAll { $0 == chat }
        }
    }

    /// The chats on a board, in its order (those Messages no longer has are left out).
    func chats(on board: Board) -> [Chat] { board.chats.compactMap { byID[$0] } }

    func isOnABoard(_ chat: String) -> Bool { store.boards.contains { $0.chats.contains(chat) } }

    var web: Bool {
        get { store.web }
        set { change { $0.web = newValue } }
    }

    var panel: Bool {
        get { store.panel }
        set { change { $0.panel = newValue } }
    }

    func keep(browsers: [Browser]) { change { $0.browsers = browsers } }

    private static func cleanName(_ name: String, or fallback: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).filter { !$0.isNewline }
        return trimmed.isEmpty ? fallback : String(trimmed.prefix(60))
    }

    // MARK: Opening in Messages

    /// Where Messages opens a chat: at its newest message, or (with none yet) a person's own chat.
    func messagesURL(for chat: Chat) async -> URL? {
        let reader = self.reader
        let guid = await Task.detached { try? reader.newestGuid(of: chat) }.value
        if let guid, let encoded = guid.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_.:"))) {
            return URL(string: "sms://open?message-guid=" + encoded)
        }
        guard !chat.isGroup, let person = chat.handles.first,
              let encoded = person.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "+@.-_"))) else { return nil }
        return URL(string: "imessage:" + encoded)
    }

    // MARK: Sending

    func send(text: String, to chat: Chat) async -> SendError? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return SendError("Nothing to send") }
        let error = await Sender.send(Sender.plans(text: text, to: chat), with: runner)
        Self.log.notice("Sent a message to \(chat.id, privacy: .public): \(error == nil ? "ok" : "failed", privacy: .public)")
        refresh(force: true)
        return error
    }

    /// Sends a file that's already somewhere Messages can read it from (see `send(file:named:to:)`).
    func send(fileAt url: URL, to chat: Chat) async -> SendError? {
        let error = await Sender.send(Sender.plans(file: url, to: chat), with: runner)
        Self.log.notice("Sent a file to \(chat.id, privacy: .public): \(error == nil ? "ok" : "failed", privacy: .public)")
        refresh(force: true)
        return error
    }

    func send(file data: Data, named name: String, to chat: Chat) async -> SendError? {
        let outgoing = self.outgoing
        let staged = await Task.detached { try? Sender.stage(data, named: name, in: outgoing) }.value
        guard let staged else { return SendError("Couldn't put the file where Messages can send it from") }
        return await send(fileAt: staged, to: chat)
    }

    /// A file from this Mac, copied first to where Messages sends from.
    func send(copyOf url: URL, to chat: Chat) async -> SendError? {
        let outgoing = self.outgoing
        let staged = await Task.detached { () -> URL? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? Sender.stage(data, named: url.lastPathComponent, in: outgoing)
        }.value
        guard let staged else { return SendError("Couldn't read that file") }
        return await send(fileAt: staged, to: chat)
    }

    // MARK: The PC page

    func boardChat(_ id: String) -> Chat? { isOnABoard(id) ? byID[id] : nil }

    func messages(of chat: Chat, before: Int64?) async -> (messages: [MessageItem], more: Bool)? {
        let reader = self.reader, names = self.names
        return await Task.detached { try? reader.messages(of: chat, before: before, names: names) }.value
    }

    /// Converts a voice message for the browser (the app sets this: it runs `afconvert`).
    var audioConverter: (@Sendable (URL) -> Data?)?

    func attachment(_ id: Int64) async -> WebResponse {
        let reader = self.reader
        let allowed = Set(store.boards.flatMap(\.chats).compactMap { byID[$0] }.flatMap(\.rowids))
        let convert = audioConverter
        return await Task.detached { () -> WebResponse in
            guard let file = try? reader.attachment(id) else { return .text(404, "No such attachment") }
            guard !file.chats.isDisjoint(with: allowed) else { return .text(404, "No such attachment") }
            return Attachments.response(for: file, audio: convert)
        }.value
    }
}
