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
        var chats: [ChatEntry]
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
            let rows = cluster.chats.compactMap { chats[$0] }.map {
                ChatEntry(id: $0.id, name: $0.name, unread: $0.unread, changed: $0.changed.map(ms), incoming: $0.incoming.map(ms), group: $0.isGroup)
            }
            return ClusterEntry(id: cluster.id, name: cluster.name, unread: rows.reduce(0) { $0 + $1.unread },
                              changed: rows.compactMap(\.changed).max(), incoming: rows.compactMap(\.incoming).max(), chats: rows)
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

/// Where leitmotif's notch sits on Messages' window (all in AppKit's coordinates): a tab flush against
/// the window's left edge near its top (below its rounded corner and title bar), that opens into a
/// drawer from the same place. Outside the window when the screen has room to its left; otherwise just
/// inside its edge, over Messages' sidebar.
enum Notch {
    static let tab = CGSize(width: 34, height: 64)
    static let open = CGSize(width: 300, height: 540)
    /// How far below the window's top the notch starts.
    static let below: CGFloat = 52

    struct Place: Equatable {
        var frame: CGRect
        /// Inside the window's edge (no room to its left), so it's square on its left, not its right.
        var inside: Bool
    }

    static func place(beside window: CGRect, screens: [CGRect], open isOpen: Bool) -> Place? {
        let area = { (screen: CGRect) -> CGFloat in let both = screen.intersection(window); return both.isNull ? 0 : both.width * both.height }
        guard let screen = screens.filter({ area($0) > 0 }).max(by: { area($0) < area($1) }) ?? screens.first else { return nil }
        let top = min(window.maxY, screen.maxY) - below
        let floor = max(window.minY + 12, screen.minY)
        let size = isOpen ? CGSize(width: open.width, height: min(open.height, top - floor)) : tab
        guard top - floor >= tab.height else { return nil }
        // One side for the tab and the drawer alike (so the drawer opens where the tab is): outside, if the
        // open drawer fits left of the window on its own screen; else just inside its edge.
        let drawer = CGRect(x: window.minX - open.width, y: top - min(open.height, top - floor), width: open.width, height: min(open.height, top - floor))
        let inside = !screen.contains(drawer)
        return Place(frame: CGRect(x: inside ? window.minX : window.minX - size.width, y: top - size.height, width: size.width, height: size.height),
                     inside: inside)
    }
}
