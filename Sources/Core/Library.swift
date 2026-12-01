import Combine
import Foundation
import os

/// Whether Messages' database could be read when last tried.
enum ReadState: Equatable, Sendable {
    case unknown, readable, notPermitted, unexpected(String)
}

/// leitmotif's model: the owner's clusters (kept in leitmotif.json), Messages' chats (read from chat.db
/// whenever it changes), sending, and what the PC page and Oyl see. The app's window and panel show it;
/// the tests drive it on a synthetic database.
@MainActor
final class Library: ObservableObject {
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
    /// A read asked for while one was going (true: forced), made once it's done.
    private var readAgain: Bool?
    /// Each chat's newest messages as last read, and when the whole database was last read for them.
    private var newest: Newest?
    private var wholeRead = Date.distantPast
    /// What the snapshot file was last written as (nil: not yet, or the write failed).
    private var written: Snapshot?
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
        let kept = Snapshot.read(snapshotURL)
        self.snapshot = kept ?? Snapshot(updated: 0, readable: false, clusters: [])
        self.written = kept
        if !FileManager.default.fileExists(atPath: storeURL.path) { save() }
        // The snapshot was boards.json before clusters had their name: that one goes (only if it's ours).
        let old = snapshotURL.deletingLastPathComponent().appendingPathComponent("boards.json")
        if old != snapshotURL, let data = try? Data(contentsOf: old), (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["leitmotif"] != nil {
            try? FileManager.default.removeItem(at: old)
        }
    }

    var readable: Bool { state == .readable }

    func chat(_ id: String) -> Chat? { byID[id] }

    /// New messages on the clusters, each chat counted once (a chat can be on several clusters).
    var unreadOnClusters: Int { Set(store.clusters.flatMap(\.allChats)).compactMap { byID[$0]?.unread }.reduce(0, +) }

    // MARK: Reading

    /// Reads Messages again if it's changed (or `force`), off the main thread; one read at a time. When it
    /// can't be read for want of permission, it's tried each time (a failed open costs nothing); when it
    /// read wrongly, only once it's changed.
    func refresh(force: Bool = false) {
        // A snapshot that couldn't be written is tried again each time.
        #if !LEITMOTIF_NO_OYL
        if written == nil { writeSnapshot() }
        #endif
        let now = MessagesReader.signature(of: reader.url)
        // The whole read every ten minutes happens on time, whether or not Messages has changed.
        let wholeDue = state == .readable && Date().timeIntervalSince(wholeRead) >= 600
        guard force || wholeDue || now == nil || now != signature || state == .unknown || state == .notPermitted else { return }
        if reading {
            readAgain = readAgain == true || force
            return
        }
        reading = true
        let (reader, names, since) = (self.reader, self.names, sinceForRead())
        Task.detached(priority: .utility) {
            let result = Result { () throws(ReadError) -> (chats: [Chat], newest: Newest) in try reader.chats(names: names, since: since) }
            await MainActor.run { self.take(result, signature: now, whole: since == nil) }
        }
    }

    /// Reads Messages now, and waits for it (for the tests).
    func reload() async {
        let (reader, names) = (self.reader, self.names)
        let since = sinceForRead()
        let now = MessagesReader.signature(of: reader.url)
        let result = await Task.detached { Result { () throws(ReadError) -> (chats: [Chat], newest: Newest) in try reader.chats(names: names, since: since) } }.value
        take(result, signature: now, whole: since == nil)
    }

    /// Only messages since the last read, but all of them every ten minutes (for messages deleted since).
    private func sinceForRead() -> Newest? { Date().timeIntervalSince(wholeRead) < 600 ? newest : nil }

    private func take(_ result: Result<(chats: [Chat], newest: Newest), ReadError>, signature: [Int64]?, whole: Bool) {
        reading = false
        switch result {
        case let .success((found, newest)):
            self.signature = signature
            self.newest = newest
            if whole { wholeRead = Date() }
            // Set only when it changes: each setting redraws everything that shows the library.
            if state != .readable {
                Self.log.notice("Messages read: \(found.count, privacy: .public) chats")
                state = .readable
            }
            if found != chats {
                chats = found
                byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            }
        case .failure(.busy):
            // Messages busy for a moment: as it was, and read again next time.
            break
        case let .failure(error):
            // Kept as last read, so a moment's trouble doesn't empty the clusters.
            let next: ReadState
            switch error {
            case .notPermitted, .busy: next = .notPermitted
            case let .unexpected(why):
                next = .unexpected(why)
                self.signature = signature
            }
            if next != state {
                if case let .unexpected(why) = next { Self.log.error("Couldn't read Messages: \(why, privacy: .public)") }
                else { Self.log.notice("Can't read Messages: no Full Disk Access") }
                state = next
            }
        }
        writeSnapshot()
        if let forced = readAgain {
            readAgain = nil
            refresh(force: forced)
        }
    }

    private func writeSnapshot() {
        let made = Snapshot.make(clusters: store.clusters, chats: byID, readable: readable, now: Date())
        if !made.sameContents(as: snapshot) { snapshot = made }
        // Built without the snapshot file (--without oyl), it's kept in memory only (the PC page shows it).
        #if !LEITMOTIF_NO_OYL
        // Written when it differs from what's on disk, and tried again next time if writing failed.
        if let written, written.sameContents(as: made), FileManager.default.fileExists(atPath: snapshotURL.path) { return }
        do {
            try snapshot.write(to: snapshotURL)
            written = snapshot
        } catch {
            written = nil
            Self.log.error("Couldn't write the clusters' snapshot: \(error.localizedDescription, privacy: .public)")
        }
        #endif
    }

    // MARK: Clusters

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
            Self.log.error("Couldn't save the clusters: \(error.localizedDescription, privacy: .public)")
        }
    }

    @discardableResult
    func addCluster(named name: String) -> String {
        let id = Ids.cluster()
        let name = Self.cleanName(name, or: "Cluster \(store.clusters.count + 1)")
        change { $0.clusters.append(Cluster(id: id, name: name, chats: [])) }
        return id
    }

    func rename(cluster id: String, to name: String) {
        let name = Self.cleanName(name, or: "")
        guard !name.isEmpty else { return }
        change { store in
            if let i = store.clusters.firstIndex(where: { $0.id == id }) { store.clusters[i].name = name }
        }
    }

    func delete(cluster id: String) {
        change { $0.clusters.removeAll { $0.id == id } }
    }

    /// Moves a cluster to `index` among the clusters.
    func move(cluster id: String, to index: Int) {
        change { store in
            guard let from = store.clusters.firstIndex(where: { $0.id == id }) else { return }
            let cluster = store.clusters.remove(at: from)
            store.clusters.insert(cluster, at: max(0, min(index, store.clusters.count)))
        }
    }

    /// Puts `chat` in the cluster, or in one of its sub-clusters (at the end, or at `index`): once in the
    /// cluster, so it leaves wherever else in it it was.
    func add(chat: String, to cluster: String, sub: String? = nil, at index: Int? = nil) {
        change { store in
            guard let i = store.clusters.firstIndex(where: { $0.id == cluster }) else { return }
            Self.place(chat, in: &store.clusters[i], sub: sub, at: index)
        }
    }

    /// Moves `chat` from one cluster to another (or to one of its sub-clusters) in one change, so Oyl never
    /// sees it in both.
    /// Dropped `onto` a chat in that list, it takes its place (after it when it comes from further up the same
    /// list, before it otherwise); else it goes at the end.
    func move(chat: String, from: String, to: String, sub: String? = nil, onto other: String? = nil) {
        change { store in
            guard let target = store.clusters.firstIndex(where: { $0.id == to }) else { return }
            let at = other.flatMap { store.clusters[target].chats(in: sub).firstIndex(of: $0) }
            if from != to, let source = store.clusters.firstIndex(where: { $0.id == from }) { Self.take(chat, from: &store.clusters[source]) }
            Self.place(chat, in: &store.clusters[target], sub: sub, at: at)
        }
    }

    /// Takes `chat` out of the cluster altogether (its sub-clusters too).
    func remove(chat: String, from cluster: String) {
        change { store in
            guard let i = store.clusters.firstIndex(where: { $0.id == cluster }) else { return }
            Self.take(chat, from: &store.clusters[i])
        }
    }

    private static func take(_ chat: String, from cluster: inout Cluster) {
        cluster.chats.removeAll { $0 == chat }
        for s in cluster.subclusters.indices { cluster.subclusters[s].chats.removeAll { $0 == chat } }
    }

    private static func place(_ chat: String, in cluster: inout Cluster, sub: String?, at index: Int?) {
        take(chat, from: &cluster)
        if let sub, let s = cluster.subclusters.firstIndex(where: { $0.id == sub }) {
            let at = index.map { max(0, min($0, cluster.subclusters[s].chats.count)) } ?? cluster.subclusters[s].chats.count
            cluster.subclusters[s].chats.insert(chat, at: at)
        } else {
            let at = index.map { max(0, min($0, cluster.chats.count)) } ?? cluster.chats.count
            cluster.chats.insert(chat, at: at)
        }
    }

    // MARK: Sub-clusters

    @discardableResult
    func addSubcluster(named name: String, in cluster: String) -> String {
        let id = Ids.cluster()
        change { store in
            guard let i = store.clusters.firstIndex(where: { $0.id == cluster }) else { return }
            store.clusters[i].subclusters.append(Subcluster(id: id, name: Self.cleanName(name, or: "Group \(store.clusters[i].subclusters.count + 1)")))
        }
        return id
    }

    func rename(sub id: String, in cluster: String, to name: String) {
        let name = Self.cleanName(name, or: "")
        guard !name.isEmpty else { return }
        change { store in
            guard let i = store.clusters.firstIndex(where: { $0.id == cluster }), let s = store.clusters[i].subclusters.firstIndex(where: { $0.id == id }) else { return }
            store.clusters[i].subclusters[s].name = name
        }
    }

    /// Moves a sub-cluster to `index` among its cluster's sub-clusters.
    func move(sub id: String, in cluster: String, to index: Int) { move(sub: id, from: cluster, to: cluster, at: index) }

    /// Moves a sub-cluster (with its chats) to `index` among another cluster's sub-clusters (the end, if
    /// nil), in one change; its chats leave wherever else they were in that cluster.
    func move(sub id: String, from source: String, to target: String, at index: Int?) {
        change { store in
            guard let s = store.clusters.firstIndex(where: { $0.id == source }), let t = store.clusters.firstIndex(where: { $0.id == target }),
                  let from = store.clusters[s].subclusters.firstIndex(where: { $0.id == id }) else { return }
            let sub = store.clusters[s].subclusters.remove(at: from)
            if s != t { for chat in sub.chats { Self.take(chat, from: &store.clusters[t]) } }
            let at = index.map { max(0, min($0, store.clusters[t].subclusters.count)) } ?? store.clusters[t].subclusters.count
            store.clusters[t].subclusters.insert(sub, at: at)
        }
    }

    /// Deletes a sub-cluster; its chats stay in the cluster.
    func delete(sub id: String, in cluster: String) {
        change { store in
            guard let i = store.clusters.firstIndex(where: { $0.id == cluster }), let s = store.clusters[i].subclusters.firstIndex(where: { $0.id == id }) else { return }
            let kept = store.clusters[i].subclusters.remove(at: s).chats
            store.clusters[i].chats += kept.filter { !store.clusters[i].chats.contains($0) }
        }
    }

    /// Every chat in a cluster (its sub-clusters' too), in its order (those Messages no longer has left out).
    func chats(on cluster: Cluster) -> [Chat] { cluster.allChats.compactMap { byID[$0] } }

    /// The chats in a cluster's own list, or in one of its sub-clusters.
    func chats(on cluster: Cluster, sub: String?) -> [Chat] { cluster.chats(in: sub).compactMap { byID[$0] } }

    func isOnACluster(_ chat: String) -> Bool { store.clusters.contains { $0.allChats.contains(chat) } }

    var web: Bool {
        get { store.web }
        set { change { $0.web = newValue } }
    }

    var panel: Bool {
        get { store.panel }
        set { change { $0.panel = newValue } }
    }

    var reveal: Bool {
        get { store.reveal }
        set { change { $0.reveal = newValue } }
    }

    var dock: Bool {
        get { store.dock }
        set { change { $0.dock = newValue } }
    }

    var introduced: Bool {
        get { store.introduced }
        set { change { $0.introduced = newValue } }
    }

    var updates: Bool {
        get { store.updates }
        set { change { $0.updates = newValue } }
    }

    var checkedUpdates: Date? {
        get { store.checkedUpdates }
        set { change { $0.checkedUpdates = newValue } }
    }

    func keep(browsers: [Browser]) { change { $0.browsers = browsers } }

    private static func cleanName(_ name: String, or fallback: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines).filter { !$0.isNewline }
        return trimmed.isEmpty ? fallback : String(trimmed.prefix(60))
    }

    // MARK: Photos

    /// Photos the owner chose in leitmotif (a group's, as Messages lets one be set), in leitmotif's folder:
    /// `photos/<chat id>.png`. They win over Messages' own.
    var photosFolder: URL { storeURL.deletingLastPathComponent().appendingPathComponent("photos", isDirectory: true) }
    /// Changes when a chosen photo does (so faces draw again).
    @Published private(set) var photoVersion = 0

    func chosenPhoto(for chat: String) -> URL? {
        let url = photosFolder.appendingPathComponent(chat + ".png")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// A chat's photo: the owner's choice in leitmotif, else Messages' own for a group.
    func photo(for chat: Chat) -> URL? { chosenPhoto(for: chat.id) ?? chat.photo }

    /// The picture at `source` as a chat's photo, made small (512 pt at most). False if it isn't a picture.
    @discardableResult
    func choosePhoto(for chat: String, from source: URL) -> Bool {
        guard let data = try? Data(contentsOf: source), let png = Attachments.png(data, longest: 512) else { return false }
        do {
            try Files.write(png, to: photosFolder.appendingPathComponent(chat + ".png"))
        } catch {
            Self.log.error("Couldn't keep a chosen photo: \(error.localizedDescription, privacy: .public)")
            return false
        }
        photoVersion += 1
        return true
    }

    func removeChosenPhoto(for chat: String) {
        try? FileManager.default.removeItem(at: photosFolder.appendingPathComponent(chat + ".png"))
        photoVersion += 1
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
        let text = Sender.withoutNUL(text).trimmingCharacters(in: .whitespacesAndNewlines)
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
        return await sendStaged(staged, to: chat)
    }

    /// A file from this Mac, copied first to where Messages sends from.
    func send(copyOf url: URL, to chat: Chat) async -> SendError? {
        let outgoing = self.outgoing
        let staged = await Task.detached { () -> URL? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? Sender.stage(data, named: url.lastPathComponent, in: outgoing)
        }.value
        guard let staged else { return SendError("Couldn't read that file") }
        return await sendStaged(staged, to: chat)
    }

    /// A staged file sent; its copy taken away again when it surely didn't go (kept otherwise: Messages
    /// sends from it, and may still be).
    private func sendStaged(_ staged: URL, to chat: Chat) async -> SendError? {
        let error = await send(fileAt: staged, to: chat)
        if let error, error.isDefinite { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
        return error
    }

    // MARK: Reading a chat (the reply sheet, the PC page)

    func messages(of chat: Chat, before: String?) async -> (messages: [MessageItem], more: Bool, cursor: String?)? {
        let reader = self.reader, names = self.names
        return await Task.detached { try? reader.messages(of: chat, before: before, names: names) }.value
    }

    /// Converts a voice message for the browser (the app sets this: it runs `afconvert`).
    var audioConverter: (@Sendable (URL) -> Data?)?
}
