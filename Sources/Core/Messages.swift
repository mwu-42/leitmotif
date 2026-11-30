import Foundation
import SQLite3

/// Why Messages' database can't be read.
enum ReadError: Error, Equatable {
    /// Not allowed (leitmotif needs Full Disk Access), or not there.
    case notPermitted
    /// Read, but not as leitmotif expects (a column it doesn't know, say): SQLite's own words, which
    /// name tables and columns, never anything in them.
    case unexpected(String)
    /// Busy or locked for a moment (Messages writing): tried again next time.
    case busy
}

/// One open, read-only connection to a Messages database. Every statement is finalized as soon as it's
/// stepped through, and the connection is closed when this goes, so no read is ever left open: an open
/// read would keep Messages from tidying its log, which would then grow without end.
final class Database {
    private let db: OpaquePointer

    init(_ url: URL) throws(ReadError) {
        var handle: OpaquePointer?
        let opened = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        guard opened == SQLITE_OK, let handle else {
            sqlite3_close_v2(handle)
            throw .notPermitted
        }
        db = handle
        sqlite3_busy_timeout(db, 2000)
        // The file opens lazily; reading its schema is the real check.
        try rows("SELECT count(*) FROM sqlite_master") { _ in }
    }

    deinit { sqlite3_close_v2(db) }

    struct Row {
        fileprivate let statement: OpaquePointer
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
        func isNull(_ i: Int32) -> Bool { sqlite3_column_type(statement, i) == SQLITE_NULL }
        func text(_ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
        func blob(_ i: Int32) -> Data? {
            guard let bytes = sqlite3_column_blob(statement, i) else { return nil }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, i)))
        }
    }

    /// Runs `sql` with `values` bound in order (Int64 or String), calling `each` for each row.
    func rows(_ sql: String, _ values: [Any] = [], _ each: (Row) -> Void) throws(ReadError) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            switch value {
            case let number as Int64: sqlite3_bind_int64(statement, place, number)
            case let number as Int: sqlite3_bind_int64(statement, place, Int64(number))
            case let text as String: sqlite3_bind_text(statement, place, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            default: sqlite3_bind_null(statement, place)
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: each(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }

    private func failure() -> ReadError {
        switch sqlite3_errcode(db) & 0xFF {
        case SQLITE_CANTOPEN, SQLITE_PERM, SQLITE_AUTH, SQLITE_NOTADB: return .notPermitted
        case SQLITE_BUSY, SQLITE_LOCKED, SQLITE_IOERR: return .busy
        default: return .unexpected(String(cString: sqlite3_errmsg(db)))
        }
    }
}

/// A message as the PC page and the reply window show it.
struct MessageItem: Codable, Equatable, Sendable {
    /// Its row in Messages' database (stable; used to page back).
    var id: Int64
    var fromMe: Bool
    /// Who sent it, in a group: a name, or their number.
    var sender: String?
    var text: String
    /// When (ms since 1970).
    var date: Int64
    var attachments: [AttachmentItem]
}

struct AttachmentItem: Codable, Equatable, Sendable {
    var id: Int64
    var name: String
    /// "image", "video", "audio" or "file": how the page shows it.
    var kind: String
}

/// An attachment's file on disk, and the chats (rows) it was sent in.
struct AttachmentFile: Equatable, Sendable {
    var url: URL
    var name: String
    var mime: String?
    var uti: String?
    var chats: Set<Int64>
    /// Wholly downloaded (Messages' transfer state 5), so it won't change.
    var complete = true
}

/// Each chat row's newest message and newest from someone else (Messages' times), and the newest message
/// row looked at: so the next read need only look at messages since (a whole read is still made now and
/// then, for messages deleted since).
struct Newest: Equatable, Sendable {
    struct Times: Equatable, Sendable {
        var changed: Int64?
        var incoming: Int64?
    }

    var row: Int64 = 0
    var chats: [Int64: Times] = [:]
    /// Each group chat row's photo, as Messages has it (a file): read again when a group's photo changes.
    var photos: [Int64: String] = [:]
}

/// Reads Messages' database (`chat.db`). Every call opens it read-only, reads, and closes it.
struct MessagesReader: Sendable {
    let url: URL
    let salt: String

    /// A message's own kind: a plain one (not a tapback, sticker reaction, or a group's rename, join or
    /// leave), which is all leitmotif shows or counts.
    static let plain = "m.item_type = 0 AND IFNULL(m.associated_message_type, 0) = 0"

    /// Every chat, Messages' rows for the same person (or group) as one, the most recently active first.
    func chats(names: Names) throws(ReadError) -> [Chat] { try chats(names: names, since: nil).chats }

    /// The same, looking only at messages since `since` (and a few before it, in case a message's chat
    /// came in a moment after it) for each chat's newest; all of them when it's nil.
    func chats(names: Names, since: Newest?) throws(ReadError) -> (chats: [Chat], newest: Newest) {
        let db = try Database(url)
        struct RowChat {
            var rowid: Int64, guid: String, identifier: String, displayName: String?, isGroup: Bool
            var handles: [String] = [], unread = 0, properties: Data?
        }
        var rows: [Int64: RowChat] = [:]
        try db.rows("SELECT ROWID, guid, chat_identifier, display_name, style, properties FROM chat WHERE IFNULL(is_archived, 0) = 0") { row in
            guard let guid = row.text(1), let identifier = row.text(2), !identifier.isEmpty else { return }
            let name = row.text(3).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            let isGroup = row.int(4) == 43
            // Only a group's properties are ever looked at (for its photo).
            rows[row.int(0)] = RowChat(rowid: row.int(0), guid: guid, identifier: identifier, displayName: name, isGroup: isGroup,
                                       properties: isGroup ? row.blob(5) : nil)
        }
        try db.rows("SELECT chj.chat_id, h.id FROM chat_handle_join chj JOIN handle h ON h.ROWID = chj.handle_id") { row in
            guard let handle = row.text(1) else { return }
            rows[row.int(0)]?.handles.append(handle)
        }
        var top: Int64 = 0
        try db.rows("SELECT IFNULL(MAX(ROWID), 0) FROM message") { top = $0.int(0) }
        // A database made again (its rows starting over) is read whole: the old one's rows mean nothing.
        let since = since.flatMap { top >= $0.row ? $0 : nil }
        var newest = since ?? Newest()
        // Walked from the messages since (by their rows, which are in order), each looked up in its chat.
        let from = since.map { max(0, $0.row - 50) } ?? 0
        try db.rows("""
            SELECT cmj.chat_id, MAX(m.date), MAX(CASE WHEN m.is_from_me = 0 THEN m.date END)
            FROM message m CROSS JOIN chat_message_join cmj ON cmj.message_id = m.ROWID
            WHERE m.ROWID > ? AND \(Self.plain) GROUP BY cmj.chat_id
            """, [from]) { row in
            var times = newest.chats[row.int(0)] ?? Newest.Times()
            if !row.isNull(1) { times.changed = max(times.changed ?? .min, row.int(1)) }
            if !row.isNull(2) { times.incoming = max(times.incoming ?? .min, row.int(2)) }
            newest.chats[row.int(0)] = times
        }
        // Groups' photos: read whole now and then, and again whenever a group's photo has changed since.
        var changedPhoto = since == nil
        if !changedPhoto {
            try db.rows("SELECT COUNT(*) FROM message WHERE ROWID > ? AND item_type = 3", [from]) { changedPhoto = $0.int(0) > 0 }
        }
        if changedPhoto {
            newest.photos = try groupPhotos(db, groups: rows.values.filter(\.isGroup).map { ($0.rowid, $0.properties) })
        }
        newest.row = top
        // Unread: from someone else, not read, and after the last message Messages has seen read in the
        // chat (which leaves out old messages left marked unread that Messages itself doesn't count).
        try db.rows("""
            SELECT cmj.chat_id, COUNT(*) FROM message m
            JOIN chat_message_join cmj ON cmj.message_id = m.ROWID JOIN chat c ON c.ROWID = cmj.chat_id
            WHERE m.is_read = 0 AND m.is_from_me = 0 AND \(Self.plain) AND m.date > IFNULL(c.last_read_message_timestamp, 0)
            GROUP BY cmj.chat_id
            """) { row in rows[row.int(0)]?.unread = Int(row.int(1)) }

        var merged: [String: Chat] = [:]
        // Sorted on keys taken out first (no lookups inside the comparison).
        let ordered = rows.values.map { (key: (newest.chats[$0.rowid]?.changed ?? 0, $0.rowid), row: $0) }.sorted { $0.key > $1.key }.map(\.row)
        for row in ordered {
            let key = row.identifier.lowercased()
            var chat = merged[key] ?? Chat(id: Ids.chat(identifier: key, salt: salt), guids: [], rowids: [], identifier: row.identifier,
                                           isGroup: row.isGroup, displayName: row.displayName, handles: [])
            chat.guids.append(row.guid)
            chat.rowids.append(row.rowid)
            chat.displayName = chat.displayName ?? row.displayName
            for handle in row.handles where !chat.handles.contains(handle) { chat.handles.append(handle) }
            chat.unread += row.unread
            if chat.photo == nil, let path = newest.photos[row.rowid] { chat.photo = Self.file(path) }
            chat.changed = max(chat.changed, newest.chats[row.rowid]?.changed.map(Self.date))
            chat.incoming = max(chat.incoming, newest.chats[row.rowid]?.incoming.map(Self.date))
            merged[key] = chat
        }
        // Sorted on keys taken out first: sorting on the chats' own fields took several times as long.
        let chats = merged.values.map { chat in
            var chat = chat
            chat.name = names.chatName(chat)
            return (key: (chat.changed ?? .distantPast, chat.id), chat: chat)
        }.sorted { $0.key > $1.key }.map(\.chat)
        return (chats, newest)
    }

    /// Each group's photo, as Messages shows it: the attachment its properties name (`groupPhotoGuid`);
    /// failing that, the picture its latest "photo changed" event carried (none if a "photo removed" came
    /// after). Files, as Messages keeps them.
    private func groupPhotos(_ db: Database, groups: [(Int64, Data?)]) throws(ReadError) -> [Int64: String] {
        var photos: [Int64: String] = [:]
        var rest: [Int64] = []
        for (rowid, properties) in groups {
            let plist = properties.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
            guard let guid = plist?["groupPhotoGuid"] as? String, !guid.isEmpty else {
                rest.append(rowid)
                continue
            }
            try db.rows("SELECT filename FROM attachment WHERE guid = ? OR original_guid = ? LIMIT 1", [guid, guid]) { row in
                if let path = row.text(0), !path.isEmpty { photos[rowid] = path }
            }
            if photos[rowid] == nil { rest.append(rowid) }
        }
        guard !rest.isEmpty else { return photos }
        try db.rows("""
            SELECT cmj.chat_id, m.group_action_type, a.filename
            FROM message m CROSS JOIN chat_message_join cmj ON cmj.message_id = m.ROWID
            LEFT JOIN message_attachment_join maj ON maj.message_id = m.ROWID LEFT JOIN attachment a ON a.ROWID = maj.attachment_id
            WHERE m.item_type = 3 AND m.group_action_type IN (1, 2) AND cmj.chat_id IN (\(rest.map(String.init).joined(separator: ",")))
            ORDER BY m.date, m.ROWID
            """) { row in
            if row.int(1) == 1, let path = row.text(2), !path.isEmpty { photos[row.int(0)] = path } else { photos[row.int(0)] = nil }
        }
        return photos
    }

    /// A path as Messages writes it ("~/Library/…"), as a file.
    static func file(_ path: String) -> URL {
        URL(fileURLWithPath: path.hasPrefix("~") ? FileManager.default.homeDirectoryForCurrentUser.path + path.dropFirst() : path)
    }

    /// A chat's messages, oldest first: the newest `limit` rows of them, or those before `before` (a
    /// cursor this gave); whether there are earlier ones, and the cursor for them. Rows with nothing to
    /// show are left out, and more are read while a page would otherwise come back empty.
    func messages(of chat: Chat, before: String? = nil, limit: Int = 60, names: Names) throws(ReadError)
        -> (messages: [MessageItem], more: Bool, cursor: String?) {
        guard !chat.rowids.isEmpty else { return ([], false, nil) }
        let db = try Database(url)
        var cursor = before.flatMap(Self.cursor)
        var shown: [MessageItem] = []
        var more = false
        for _ in 0..<10 {
            let page = try page(db, chat: chat, before: cursor, limit: limit, names: names)
            shown = page.shown + shown
            more = page.more
            cursor = page.oldest
            if !shown.isEmpty || !more { break }
        }
        return (shown, more, more ? cursor.map { "\($0.date)-\($0.row)" } : nil)
    }

    /// "date-row" read back.
    static func cursor(_ text: String) -> (date: Int64, row: Int64)? {
        let parts = text.split(separator: "-")
        guard parts.count == 2, let date = Int64(parts[0]), let row = Int64(parts[1]) else { return nil }
        return (date, row)
    }

    private func page(_ db: Database, chat: Chat, before: (date: Int64, row: Int64)?, limit: Int, names: Names) throws(ReadError)
        -> (shown: [MessageItem], more: Bool, oldest: (date: Int64, row: Int64)?) {
        let chats = chat.rowids.map(String.init).joined(separator: ",")
        var values: [Any] = []
        var after = ""
        if let before {
            after = "AND (m.date, m.ROWID) < (?, ?)"
            values += [before.date, before.row]
        }
        values.append(limit + 1)
        var found: [MessageItem] = []
        var stamps: [Int64] = []
        try db.rows("""
            SELECT m.ROWID, m.is_from_me, h.id, m.text, m.attributedBody, m.date
            FROM chat_message_join cmj JOIN message m ON m.ROWID = cmj.message_id LEFT JOIN handle h ON h.ROWID = m.handle_id
            WHERE cmj.chat_id IN (\(chats)) AND \(Self.plain) \(after)
            ORDER BY m.date DESC, m.ROWID DESC LIMIT ?
            """, values) { row in
            let fromMe = row.int(1) != 0
            let sender = fromMe ? nil : row.text(2).map { names.name(of: $0) ?? Names.pretty($0) }
            found.append(MessageItem(id: row.int(0), fromMe: fromMe, sender: sender, text: Self.text(row.text(3), row.blob(4)),
                                     date: ms(Self.date(row.int(5))), attachments: []))
            stamps.append(row.int(5))
        }
        let more = found.count > limit
        if more {
            found.removeLast()
            stamps.removeLast()
        }
        let oldest = found.last.map { (date: stamps[stamps.count - 1], row: $0.id) }
        if !found.isEmpty {
            let ids = found.map { String($0.id) }.joined(separator: ",")
            var attached: [Int64: [AttachmentItem]] = [:]
            try db.rows("""
                SELECT maj.message_id, a.ROWID, a.transfer_name, a.filename, a.mime_type, a.uti
                FROM message_attachment_join maj JOIN attachment a ON a.ROWID = maj.attachment_id
                WHERE maj.message_id IN (\(ids)) AND IFNULL(a.hide_attachment, 0) = 0 ORDER BY a.ROWID
                """) { row in
                let name = row.text(2) ?? row.text(3).map { ($0 as NSString).lastPathComponent } ?? "attachment"
                attached[row.int(0), default: []].append(AttachmentItem(id: row.int(1), name: name, kind: Attachments.kind(mime: row.text(4), uti: row.text(5))))
            }
            for index in found.indices { found[index].attachments = attached[found[index].id] ?? [] }
        }
        // Nothing to show (a message unsent, an app's balloon, a sticker's empty carrier): left out.
        return (found.filter { !$0.text.isEmpty || !$0.attachments.isEmpty }.reversed(), more, oldest)
    }

    /// An attachment's file, and the chats it was in.
    func attachment(_ id: Int64) throws(ReadError) -> AttachmentFile? {
        let db = try Database(url)
        var file: AttachmentFile?
        try db.rows("""
            SELECT a.filename, a.transfer_name, a.mime_type, a.uti, cmj.chat_id, a.transfer_state FROM attachment a
            JOIN message_attachment_join maj ON maj.attachment_id = a.ROWID JOIN chat_message_join cmj ON cmj.message_id = maj.message_id
            WHERE a.ROWID = ?
            """, [id]) { row in
            guard let path = row.text(0), !path.isEmpty else { return }
            if file == nil {
                let url = Self.file(path)
                file = AttachmentFile(url: url, name: row.text(1) ?? url.lastPathComponent, mime: row.text(2), uti: row.text(3), chats: [],
                                      complete: row.isNull(5) || row.int(5) == 5)
            }
            file?.chats.insert(row.int(4))
        }
        return file
    }

    /// The guid of a chat's newest message, to open the chat there in Messages.
    func newestGuid(of chat: Chat) throws(ReadError) -> String? {
        guard !chat.rowids.isEmpty else { return nil }
        let db = try Database(url)
        var guid: String?
        try db.rows("""
            SELECT m.guid FROM chat_message_join cmj JOIN message m ON m.ROWID = cmj.message_id
            WHERE cmj.chat_id IN (\(chat.rowids.map(String.init).joined(separator: ","))) AND \(Self.plain)
            ORDER BY m.date DESC LIMIT 1
            """) { guid = $0.text(0) }
        return guid
    }

    /// A message's text: its `text`, or else what's in its `attributedBody`; without the placeholders
    /// that stand for its attachments.
    static func text(_ text: String?, _ body: Data?) -> String {
        var found = text ?? ""
        if found.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let body { found = TypedStream.text(body) ?? "" }
        return found.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Messages' times: nanoseconds since 2001 (seconds, before macOS 10.13).
    static func date(_ stamp: Int64) -> Date {
        Date(timeIntervalSinceReferenceDate: stamp > 100_000_000_000 ? Double(stamp) / 1_000_000_000 : Double(stamp))
    }

    static func stamp(_ date: Date) -> Int64 { Int64(date.timeIntervalSinceReferenceDate * 1_000_000_000) }

    /// What changes when Messages writes: the database's and its log's sizes and times. Cheap (two
    /// stats), so it's looked at every second; the database is only read when it differs. Nil without
    /// permission to look.
    static func signature(of url: URL) -> [Int64]? {
        var all: [Int64] = []
        for path in [url.path, url.path + "-wal"] {
            var info = stat()
            if stat(path, &info) == 0 {
                all += [Int64(info.st_size), Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec), Int64(info.st_ino)]
            } else if path == url.path {
                return nil
            }
        }
        return all
    }
}

private func max(_ a: Date?, _ b: Date?) -> Date? {
    switch (a, b) {
    case let (a?, b?): return Swift.max(a, b)
    default: return a ?? b
    }
}
