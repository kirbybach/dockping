import Foundation
import SQLite3

/// ChatGPT Work conversations can exist only in the desktop catalog. Keep
/// this read independent of the Codex history connection and its transaction.
struct ChatCatalog {
    private let file: URL

    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")) {
        file = directory.appendingPathComponent("sqlite/codex.db")
    }

    func read(at now: TimeInterval, titles: Bool) -> [ChatRow]? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              sqlite3_db_readonly(db, "main") == 1 else { return nil }
        sqlite3_busy_timeout(db, 35)
        guard sqlite3_exec(db, "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON; PRAGMA temp_store=MEMORY;",
                           nil, nil, nil) == SQLITE_OK else { return nil }

        // Short-lived connections also handle client profile and file swaps.
        // Never select message history, timeline payloads or account identifiers.
        // Some clients also track a live turn before the catalog timestamp
        // advances. Collapse repeated observations and ignore stale launches.
        let hasTurns = ["thread_id", "observed_at_ms"].allSatisfy { (name: String) in
            sqlite3_table_column_metadata(db, "main", "active_chat_turns", name, nil, nil, nil, nil, nil) == SQLITE_OK
        }
        let active = hasTurns ? """
            SELECT thread_id, MAX(observed_at_ms) / 1000.0 AS started
            FROM active_chat_turns WHERE observed_at_ms > ?3 AND observed_at_ms <= ?2 * 1000
            GROUP BY thread_id
            """ : "SELECT NULL AS thread_id, NULL AS started WHERE 0"
        let sql = """
        WITH active AS (\(active))
        SELECT c.thread_id, \(titles ? "c.display_title" : "NULL"), c.source_updated_at,
               c.chatgpt_async_status, a.started
        FROM local_thread_catalog_hosts h JOIN local_thread_catalog c ON c.host_id=h.host_id
        LEFT JOIN active a ON a.thread_id=c.thread_id
        WHERE h.host_kind='chatgpt' AND c.source_kind='chatgpt' AND c.missing_candidate=0
          AND (c.source_updated_at >= ?1 OR a.started IS NOT NULL) AND c.source_updated_at <= ?2
        ORDER BY MAX(c.source_updated_at, IFNULL(a.started, 0)) DESC LIMIT 128
        """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_double(statement, 1, now - 86400)
        sqlite3_bind_double(statement, 2, now + 60)
        if hasTurns { sqlite3_bind_double(statement, 3, (now - 1800) * 1000) }
        var seen = Set<String>()
        var rows = [ChatRow]()
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return rows }
            guard step == SQLITE_ROW else { return nil }
            guard let raw = sqlite3_column_text(statement, 0),
                  let uuid = UUID(uuidString: String(cString: raw)) else { continue }
            let id = uuid.uuidString.lowercased()
            guard seen.insert(id).inserted,
                  let link = ChatLink(URL(string: "https://chatgpt.com/c/\(id)")) else { continue }
            let updated = sqlite3_column_double(statement, 2)
            let started = sqlite3_column_double(statement, 4)
            let timestamp = max(started, updated)
            let phase: ChatPhase
            // The Mac client clears the async status when an open reply
            // finishes. Recency alone cannot establish work or completion.
            if started > 0 && started >= updated {
                phase = .thinking
            } else if sqlite3_column_type(statement, 3) == SQLITE_INTEGER {
                switch sqlite3_column_int64(statement, 3) {
                case 3 where now - updated < 1800: phase = .thinking
                case 4: phase = .unread
                default: phase = .recent
                }
            } else {
                phase = .recent
            }
            let name = sqlite3_column_text(statement, 1).map { ChatRow.cleanTitle(String(cString: $0)) } ?? ""
            rows.append(ChatRow(source: .catalog, id: id, title: name.isEmpty ? "ChatGPT" : name,
                                phase: phase, timestamp: timestamp, turn: String(timestamp), link: link))
        }
    }
}
