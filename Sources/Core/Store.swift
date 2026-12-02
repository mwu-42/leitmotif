import CryptoKit
import Foundation

/// Where leitmotif keeps things. `LEITMOTIF_HOME` moves its folder (for tests and scratch runs, and for
/// Oyl's own headless tests); `LEITMOTIF_CHATDB` points it at another Messages database (a synthetic
/// one: never a copy of the real one).
enum Paths {
    static var folder: URL {
        if let home = ProcessInfo.processInfo.environment["LEITMOTIF_HOME"], !home.isEmpty { return URL(fileURLWithPath: home, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/leitmotif", isDirectory: true)
    }

    /// The clusters and settings (leitmotif's own; nobody else writes it).
    static var store: URL { folder.appendingPathComponent("leitmotif.json") }
    /// The snapshot Oyl reads (see docs/oyl-integration.md).
    static var snapshot: URL { folder.appendingPathComponent("clusters.json") }

    static var messages: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages", isDirectory: true) }

    static var chatDB: URL {
        if let db = ProcessInfo.processInfo.environment["LEITMOTIF_CHATDB"], !db.isEmpty { return URL(fileURLWithPath: db) }
        return messages.appendingPathComponent("chat.db")
    }

    /// Whether leitmotif is pointed somewhere other than the owner's real things (a scratch run).
    static var isScratch: Bool { ProcessInfo.processInfo.environment["LEITMOTIF_HOME"].map { !$0.isEmpty } ?? false }
}

/// A cluster: a named grouping of chats, in the owner's order.
struct Cluster: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    /// Its own chat ids (`Chat.id`, not in one of its sub-clusters), in the order shown.
    var chats: [String]
    /// Groupings within it, one level deep, each with chats of its own.
    var subclusters: [Subcluster] = []

    init(id: String, name: String, chats: [String], subclusters: [Subcluster] = []) {
        (self.id, self.name, self.chats, self.subclusters) = (id, name, chats, subclusters)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Cluster"
        chats = try c.decodeIfPresent([String].self, forKey: .chats) ?? []
        subclusters = try c.decodeIfPresent([Subcluster].self, forKey: .subclusters) ?? []
    }

    /// Every chat in it, its own then its sub-clusters', each once.
    var allChats: [String] {
        var seen = Set<String>()
        return (chats + subclusters.flatMap(\.chats)).filter { seen.insert($0).inserted }
    }

    /// The chats in it or in one of its sub-clusters (nil: its own).
    func chats(in sub: String?) -> [String] { sub.map { id in subclusters.first { $0.id == id }?.chats ?? [] } ?? chats }
}

/// A grouping within a cluster, with chats of its own.
struct Subcluster: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var chats: [String] = []
}

/// A browser paired with the PC page, known by its key's hash (the key's only in the browser).
struct Browser: Codable, Equatable, Sendable {
    var hash: String
    var name: String
    var paired: Date
    var seen: Date
}

/// leitmotif.json: the clusters, the settings, the browsers paired with the PC page, and the salt that
/// makes chat ids opaque. Written whole and atomically, readable by the owner alone.
struct StoreFile: Codable, Equatable, Sendable {
    var leitmotif = 1
    var salt: String
    var clusters: [Cluster] = []
    var web = false
    var panel = true
    /// Messages' list of conversations scrolled to the chat leitmotif opens.
    var reveal = true
    /// The clusters' window opened over Messages' own list of chats.
    var dock = true
    /// The few lines on how to use leitmotif have been seen (they're shown at launch till then).
    var introduced = false
    /// Looking for a newer leitmotif once a week (`Updates`), and when it last did.
    var updates = true
    var checkedUpdates: Date?
    /// A small mark in the menu bar rather than an icon in the Dock.
    var menuBar = true
    var browsers: [Browser] = []

    init(salt: String) { self.salt = salt }

    // Read tolerantly: a field this version doesn't have yet (or a later one added) takes its default,
    // so a new field never sets the clusters aside, or changes the salt and with it every chat's id.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        salt = try c.decode(String.self, forKey: .salt)
        leitmotif = try c.decodeIfPresent(Int.self, forKey: .leitmotif) ?? 1
        // Kept on disk as "boards", their name before (so an older leitmotif still reads them); "clusters"
        // as a build or two wrote it.
        let other = try decoder.container(keyedBy: Other.self)
        clusters = try c.decodeIfPresent([Cluster].self, forKey: .clusters) ?? other.decodeIfPresent([Cluster].self, forKey: .clusters) ?? []
        web = try c.decodeIfPresent(Bool.self, forKey: .web) ?? false
        panel = try c.decodeIfPresent(Bool.self, forKey: .panel) ?? true
        reveal = try c.decodeIfPresent(Bool.self, forKey: .reveal) ?? true
        dock = try c.decodeIfPresent(Bool.self, forKey: .dock) ?? true
        introduced = try c.decodeIfPresent(Bool.self, forKey: .introduced) ?? false
        updates = try c.decodeIfPresent(Bool.self, forKey: .updates) ?? true
        checkedUpdates = try? c.decodeIfPresent(Date.self, forKey: .checkedUpdates)
        menuBar = try c.decodeIfPresent(Bool.self, forKey: .menuBar) ?? true
        browsers = (try? c.decodeIfPresent([Browser].self, forKey: .browsers)) ?? []
    }

    /// leitmotif.json is leitmotif's own (no one else reads it), so it keeps its old spelling.
    enum CodingKeys: String, CodingKey {
        case leitmotif, salt, web, panel, reveal, dock, introduced, updates, checkedUpdates, menuBar, browsers
        case clusters = "boards"
    }

    private enum Other: String, CodingKey { case clusters }

    static func fresh() -> StoreFile { StoreFile(salt: Ids.random(16)) }

    static func load(from url: URL) -> StoreFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try? decoder.decode(StoreFile.self, from: data)
    }

    /// The store at `url`, or a fresh one if there's none. A file that's there but can't be read is
    /// set aside (never overwritten), so a bad edit can't lose the clusters.
    static func loadOrCreate(at url: URL) -> StoreFile {
        if let kept = load(from: url) { return kept }
        if FileManager.default.fileExists(atPath: url.path) {
            let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
        }
        return fresh()
    }

    func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        try Files.write(try encoder.encode(self), to: url)
    }
}

enum Files {
    /// `data` into `url` whole (written aside, then moved in), readable by the owner alone.
    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

enum Ids {
    /// `count` random bytes as hex.
    static func random(_ count: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return hex(bytes)
    }

    /// A chat's id: opaque (a salted hash of its identifier, which is a phone number or an address
    /// for a one-to-one chat), so it can be logged and handed to Oyl. The same for a person's SMS and
    /// iMessage chats, which Messages shows as one.
    static func chat(identifier: String, salt: String) -> String {
        let digest = SHA256.hash(data: Data((salt + "|" + identifier.lowercased()).utf8))
        return "c" + hex(digest.prefix(8))
    }

    static func cluster() -> String { "b" + random(6) }

    static func sha256(_ text: String) -> String {
        hex(SHA256.hash(data: Data(text.utf8)))
    }

    /// Bytes as lowercase hex. Not String(format:), which is several times slower, and this runs for every
    /// chat on every read.
    static func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined() }
}
