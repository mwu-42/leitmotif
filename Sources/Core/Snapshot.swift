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

/// What Oyl reads: `boards.json` in leitmotif's folder, and `leitmotif boards --json` (the same). See
/// docs/oyl-integration.md; any change here needs an entry in docs/oyl-changes.md.
struct Snapshot: Codable, Equatable, Sendable {
    var leitmotif = 1
    /// When its contents last changed (ms since 1970).
    var updated: Int64
    /// Whether leitmotif can read Messages (it needs Full Disk Access). False: the boards are there but
    /// their chats' counts and times aren't known.
    var readable: Bool
    var boards: [BoardEntry]

    struct BoardEntry: Codable, Equatable, Sendable {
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

    static func make(boards: [Board], chats: [String: Chat], readable: Bool, now: Date) -> Snapshot {
        let entries = boards.map { board -> BoardEntry in
            let rows = board.chats.compactMap { chats[$0] }.map {
                ChatEntry(id: $0.id, name: $0.name, unread: $0.unread, changed: $0.changed.map(ms), incoming: $0.incoming.map(ms), group: $0.isGroup)
            }
            return BoardEntry(id: board.id, name: board.name, unread: rows.reduce(0) { $0 + $1.unread },
                              changed: rows.compactMap(\.changed).max(), incoming: rows.compactMap(\.incoming).max(), chats: rows)
        }
        return Snapshot(updated: ms(now), readable: readable, boards: entries)
    }

    /// The same, but for when it was made.
    func sameContents(as other: Snapshot) -> Bool { readable == other.readable && boards == other.boards && leitmotif == other.leitmotif }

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

/// Where a panel goes beside a window (all in AppKit's coordinates): on its right if that's on a
/// screen, else on its left, else just inside its right edge (a full-screen window); top-aligned, as
/// tall as the window (at most 720), within its screen. Nil when there's no room at all.
enum Beside {
    static func place(width: CGFloat, gap: CGFloat, beside window: CGRect, screens: [CGRect]) -> CGRect? {
        // The screen holding most of the window.
        let area = { (screen: CGRect) -> CGFloat in let both = screen.intersection(window); return both.isNull ? 0 : both.width * both.height }
        guard let screen = screens.filter({ area($0) > 0 }).max(by: { area($0) < area($1) }) ?? screens.first else { return nil }
        let top = min(window.maxY, screen.maxY), bottom = max(window.minY, screen.minY)
        let height = min(top - bottom, 720)
        guard height >= 120 else { return nil }
        let y = top - height
        let right = CGRect(x: window.maxX + gap, y: y, width: width, height: height)
        if screens.contains(where: { $0.contains(right) }) { return right }
        let left = CGRect(x: window.minX - gap - width, y: y, width: width, height: height)
        if screens.contains(where: { $0.contains(left) }) { return left }
        return CGRect(x: min(window.maxX, screen.maxX) - width - gap, y: y, width: width, height: height)
    }
}
