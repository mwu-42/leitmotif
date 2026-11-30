import Foundation

/// One conversation as leitmotif shows it: Messages' chat rows for the same identifier taken as one
/// (a person's SMS and iMessage chats, say), as Messages itself shows them.
struct Chat: Equatable, Sendable, Identifiable {
    /// Opaque (see `Ids.chat`): safe to log and to hand to Oyl.
    var id: String
    /// The chat rows' guids, the most recently active first (sending goes to the first).
    var guids: [String]
    var rowids: [Int64]
    /// The phone number, address or group id Messages knows it by. Private: never logged.
    var identifier: String
    var isGroup: Bool
    /// A group's own name, if it's been given one.
    var displayName: String?
    /// The other people's handles (numbers, addresses). Private.
    var handles: [String]
    var unread = 0
    /// Its newest message, and its newest from someone else.
    var changed: Date?
    var incoming: Date?
    /// What it's called: its name, or its people's names (from Contacts when allowed), or their numbers.
    var name = ""
    /// A group's photo, as Messages has it (a file of Messages'); nil for none, or a person's chat.
    var photo: URL?
}

/// What Oyl reads: `clusters.json` in leitmotif's folder, and `leitmotif clusters --json` (the same). See
/// docs/oyl-integration.md; any change here needs an entry in docs/oyl-changes.md.
struct Snapshot: Codable, Equatable, Sendable {
    var leitmotif = 1
    /// When its contents last changed (ms since 1970).
    var updated: Int64
    /// Whether leitmotif can read Messages (it needs Full Disk Access). False: the clusters are there but
    /// their chats' counts and times aren't known.
    var readable: Bool
    var clusters: [ClusterEntry]

    struct ClusterEntry: Codable, Equatable, Sendable {
        var id: String
        var name: String
        /// Its chats' unread messages, together.
        var unread: Int
        /// Its newest message, and its newest from someone else (ms); absent if none.
        var changed: Int64?
        var incoming: Int64?
        /// Every chat in it, its sub-clusters' included.
        var chats: [ChatEntry]
        /// Its sub-clusters, if it has any: each one's name, and which of its chats are in it.
        var subclusters: [SubEntry]?
    }

    struct SubEntry: Codable, Equatable, Sendable {
        var id: String
        var name: String
        /// Chat ids (each also in the cluster's `chats`).
        var chats: [String]
    }

    struct ChatEntry: Codable, Equatable, Sendable {
        var id: String
        var name: String
        var unread: Int
        var changed: Int64?
        var incoming: Int64?
        var group: Bool
    }

    static func make(clusters: [Cluster], chats: [String: Chat], readable: Bool, now: Date) -> Snapshot {
        let entries = clusters.map { cluster -> ClusterEntry in
            let rows = cluster.allChats.compactMap { chats[$0] }.map {
                ChatEntry(id: $0.id, name: $0.name, unread: $0.unread, changed: $0.changed.map(ms), incoming: $0.incoming.map(ms), group: $0.isGroup)
            }
            return ClusterEntry(id: cluster.id, name: cluster.name, unread: rows.reduce(0) { $0 + $1.unread },
                              changed: rows.compactMap(\.changed).max(), incoming: rows.compactMap(\.incoming).max(), chats: rows,
                              subclusters: cluster.subclusters.isEmpty ? nil : cluster.subclusters.map {
                                  SubEntry(id: $0.id, name: $0.name, chats: $0.chats.filter { chats[$0] != nil })
                              })
        }
        return Snapshot(updated: ms(now), readable: readable, clusters: entries)
    }

    /// The same, but for when it was made.
    func sameContents(as other: Snapshot) -> Bool { readable == other.readable && clusters == other.clusters && leitmotif == other.leitmotif }

    var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data("{}".utf8)
    }

    static func read(_ url: URL) -> Snapshot? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) } }

    /// Written to `url` only if its contents differ from what's there (Oyl watches the file), keeping
    /// the old `updated` otherwise. True if it wrote.
    @discardableResult
    func write(to url: URL) throws -> Bool {
        if let kept = Snapshot.read(url), kept.sameContents(as: self) { return false }
        try Files.write(data, to: url)
        return true
    }
}

func ms(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

/// Where leitmotif's notch sits on Messages' window (all in AppKit's coordinates): the Mac's notch turned
/// on its side, slim and long, on the outside of the window's left edge near its top (below its rounded
/// corner and title bar). It opens into a drawer from the same place, always outside the window: as wide
/// as the room to its left allows (up to 200 pt). It never covers any of Messages' window: with no room for
/// it to the window's left, there's no notch.
enum Notch {
    /// Folded: its depth out from the window, and its length along the window's edge (its ears included).
    static let tab = CGSize(width: 14, height: 190)
    /// Pointed at: a little bigger, popped out.
    static let popped = CGSize(width: 20, height: 202)
    /// Open: two faces across at most.
    static let open = CGSize(width: 200, height: 540)
    /// The narrowest a drawer may be (one face across).
    static let narrowest: CGFloat = 120
    /// The curves where it meets the window's edge (the notch's "ears").
    static let ear: CGFloat = 6
    /// How far below the window's top the notch starts.
    static let below: CGFloat = 52
    /// The shortest it may be, on a short window.
    static let shortest: CGFloat = 80

    struct Place: Equatable {
        var frame: CGRect
    }

    /// The folded notch's place (`open` false), or the open drawer's; nil where there's no room.
    static func place(beside window: CGRect, screens: [CGRect], open isOpen: Bool, popped isPopped: Bool = false) -> Place? {
        let area = { (screen: CGRect) -> CGFloat in let both = screen.intersection(window); return both.isNull ? 0 : both.width * both.height }
        guard let screen = screens.filter({ area($0) > 0 }).max(by: { area($0) < area($1) }) ?? screens.first else { return nil }
        let top = min(window.maxY, screen.maxY) - below
        let room = top - max(window.minY + 12, screen.minY)
        // Room to the window's left on its own screen (never across on another display).
        let left = window.minX - screen.minX
        guard room >= shortest, left >= popped.width else { return nil }
        if !isOpen {
            let size = isPopped ? popped : tab
            // Popped out from its own middle, along the window's edge.
            let length = min(tab.height, room), grown = isPopped ? (size.height - tab.height) / 2 : 0
            return Place(frame: CGRect(x: window.minX - size.width, y: top - length - grown, width: size.width, height: length + 2 * grown))
        }
        let width = min(open.width, left)
        guard width >= narrowest else { return nil }
        let height = max(min(tab.height, room), min(open.height, room))
        return Place(frame: CGRect(x: window.minX - width, y: top - height, width: width, height: height))
    }
}
