import Foundation
import SQLite3

/// A made-up Messages database, built in the test: the tables and columns leitmotif reads, as Messages
/// has them (from BlueBubbles' entities), with invented people and messages. Never a copy of a real one.
final class Synthetic {
    let url: URL
    private var db: OpaquePointer?
    /// Now, as the test sees it.
    let now = Date()

    init(at url: URL) {
        precondition(!url.path.contains("/Library/Messages"), "tests never touch the real Messages folder")
        self.url = url
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(atPath: url.path + "-wal")
        try? FileManager.default.removeItem(atPath: url.path + "-shm")
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { fatalError("couldn't make the synthetic database") }
        exec("""
            PRAGMA journal_mode = WAL;
            CREATE TABLE chat (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, guid TEXT UNIQUE NOT NULL, style INTEGER, state INTEGER,
              account_id TEXT, properties BLOB, chat_identifier TEXT, service_name TEXT, room_name TEXT, account_login TEXT,
              is_archived INTEGER DEFAULT 0, last_addressed_handle TEXT, display_name TEXT, group_id TEXT, is_filtered INTEGER DEFAULT 0,
              successful_query INTEGER, last_read_message_timestamp INTEGER DEFAULT 0);
            CREATE TABLE handle (ROWID INTEGER PRIMARY KEY AUTOINCREMENT UNIQUE, id TEXT NOT NULL, country TEXT, service TEXT NOT NULL,
              uncanonicalized_id TEXT, person_centric_id TEXT, UNIQUE (id, service));
            CREATE TABLE chat_handle_join (chat_id INTEGER REFERENCES chat (ROWID) ON DELETE CASCADE,
              handle_id INTEGER REFERENCES handle (ROWID) ON DELETE CASCADE, UNIQUE(chat_id, handle_id));
            CREATE TABLE message (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, guid TEXT UNIQUE NOT NULL, text TEXT, replace INTEGER DEFAULT 0,
              service_center TEXT, handle_id INTEGER DEFAULT 0, subject TEXT, country TEXT, attributedBody BLOB, version INTEGER DEFAULT 0,
              type INTEGER DEFAULT 0, service TEXT, account TEXT, account_guid TEXT, error INTEGER DEFAULT 0, date INTEGER,
              date_read INTEGER, date_delivered INTEGER, is_delivered INTEGER DEFAULT 0, is_finished INTEGER DEFAULT 0,
              is_emote INTEGER DEFAULT 0, is_from_me INTEGER DEFAULT 0, is_empty INTEGER DEFAULT 0, is_read INTEGER DEFAULT 0,
              is_system_message INTEGER DEFAULT 0, is_sent INTEGER DEFAULT 0, cache_has_attachments INTEGER DEFAULT 0,
              item_type INTEGER DEFAULT 0, other_handle INTEGER DEFAULT 0, group_title TEXT, group_action_type INTEGER DEFAULT 0,
              associated_message_guid TEXT, associated_message_type INTEGER DEFAULT 0, balloon_bundle_id TEXT,
              thread_originator_guid TEXT, date_edited INTEGER DEFAULT 0, date_retracted INTEGER DEFAULT 0, part_count INTEGER);
            CREATE TABLE chat_message_join (chat_id INTEGER REFERENCES chat (ROWID) ON DELETE CASCADE,
              message_id INTEGER REFERENCES message (ROWID) ON DELETE CASCADE, message_date INTEGER DEFAULT 0, PRIMARY KEY (chat_id, message_id));
            CREATE TABLE attachment (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, guid TEXT UNIQUE NOT NULL, created_date INTEGER DEFAULT 0,
              start_date INTEGER DEFAULT 0, filename TEXT, uti TEXT, mime_type TEXT, transfer_state INTEGER DEFAULT 0,
              is_outgoing INTEGER DEFAULT 0, user_info BLOB, transfer_name TEXT, total_bytes INTEGER DEFAULT 0, is_sticker INTEGER DEFAULT 0,
              hide_attachment INTEGER DEFAULT 0, original_guid TEXT);
            CREATE TABLE message_attachment_join (message_id INTEGER REFERENCES message (ROWID) ON DELETE CASCADE,
              attachment_id INTEGER REFERENCES attachment (ROWID) ON DELETE CASCADE, UNIQUE(message_id, attachment_id));
            CREATE INDEX message_idx_date ON message(date);
            CREATE INDEX message_idx_is_read ON message(is_read, is_from_me, is_finished);
            CREATE INDEX chat_message_join_idx_message_date_id_chat_id ON chat_message_join(chat_id, message_date, message_id);
            CREATE INDEX chat_message_join_idx_message_id_only ON chat_message_join(message_id);
            """)
    }

    deinit {
        prepared.values.forEach { sqlite3_finalize($0) }
        sqlite3_close(db)
    }

    func exec(_ sql: String) {
        var error: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &error) != SQLITE_OK {
            let why = error.map { String(cString: $0) } ?? "?"
            fatalError("synthetic database: \(why)")
        }
    }

    /// Each insert's statement, prepared once: the big database makes 200,000 rows with the same two.
    private var prepared: [String: OpaquePointer] = [:]

    private func insert(_ sql: String, _ values: [Any?]) -> Int64 {
        var statement = prepared[sql]
        if statement == nil {
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { fatalError(String(cString: sqlite3_errmsg(db))) }
            prepared[sql] = statement
        }
        defer { sqlite3_reset(statement) }
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            switch value {
            case let number as Int64: sqlite3_bind_int64(statement, place, number)
            case let number as Int: sqlite3_bind_int64(statement, place, Int64(number))
            case let text as String: sqlite3_bind_text(statement, place, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case let data as Data: _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, place, $0.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            default: sqlite3_bind_null(statement, place)
            }
        }
        guard sqlite3_step(statement) == SQLITE_DONE else { fatalError(String(cString: sqlite3_errmsg(db))) }
        return sqlite3_last_insert_rowid(db)
    }

    @discardableResult
    func handle(_ id: String) -> Int64 { insert("INSERT INTO handle (id, service) VALUES (?, 'iMessage')", [id]) }

    @discardableResult
    func chat(_ guid: String, identifier: String, group: Bool = false, name: String? = nil, handles: [Int64], archived: Bool = false,
              lastRead: Date? = nil, properties: [String: Any]? = nil) -> Int64 {
        let plist = properties.flatMap { try? PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0) }
        let id = insert("INSERT INTO chat (guid, chat_identifier, style, display_name, is_archived, last_read_message_timestamp, service_name, properties) VALUES (?, ?, ?, ?, ?, ?, 'iMessage', ?)",
                        [guid, identifier, group ? 43 : 45, name, archived ? 1 : 0, lastRead.map(MessagesReader.stamp) ?? 0, plist])
        for handle in handles { _ = insert("INSERT INTO chat_handle_join (chat_id, handle_id) VALUES (?, ?)", [id, handle]) }
        return id
    }

    /// A message in `chat`, `ago` seconds before now. `body` puts the text in attributedBody only (as
    /// macOS 13 and later mostly do).
    @discardableResult
    func message(in chat: Int64, from handle: Int64?, _ text: String?, ago: TimeInterval, read: Bool = true, body: Bool = false,
                 tapback: Int = 0, itemType: Int = 0, groupAction: Int = 0) -> Int64 {
        let date = MessagesReader.stamp(now.addingTimeInterval(-ago))
        let blob = body ? text.map { NSArchiver.archivedData(withRootObject: NSAttributedString(string: $0)) } : nil
        let id = insert("""
            INSERT INTO message (guid, text, attributedBody, handle_id, date, is_from_me, is_read, associated_message_type, item_type, is_finished, group_action_type)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?)
            """, ["synthetic-\(UUID().uuidString)", body ? nil : text, blob, handle ?? 0, date, handle == nil ? 1 : 0, read || handle == nil ? 1 : 0, tapback, itemType, groupAction])
        _ = insert("INSERT INTO chat_message_join (chat_id, message_id, message_date) VALUES (?, ?, ?)", [chat, id, date])
        return id
    }

    @discardableResult
    func attach(to message: Int64?, file: URL, mime: String, uti: String, name: String, guid: String? = nil) -> Int64 {
        let id = insert("INSERT INTO attachment (guid, filename, mime_type, uti, transfer_name, transfer_state) VALUES (?, ?, ?, ?, ?, 5)",
                        [guid ?? "synthetic-\(UUID().uuidString)", file.path, mime, uti, name])
        guard let message else { return id }
        _ = insert("INSERT INTO message_attachment_join (message_id, attachment_id) VALUES (?, ?)", [message, id])
        exec("UPDATE message SET cache_has_attachments = 1, text = '\u{FFFC}' WHERE ROWID = \(message)")
        return id
    }

    func markRead(chat: Int64) {
        exec("UPDATE message SET is_read = 1 WHERE ROWID IN (SELECT message_id FROM chat_message_join WHERE chat_id = \(chat))")
    }
}
