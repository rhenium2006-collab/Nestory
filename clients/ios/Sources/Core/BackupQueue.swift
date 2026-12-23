import Foundation
import SQLite3

/// Rows survive process termination. A confirmed upload removes just its own row.
/// Only uncertain transfers return to the server-check stage on recovery.
actor BackupQueue {
    private let db: OpaquePointer
    private let scope: String
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(file: URL, scope: String) throws {
        self.scope = scope
        var connection: OpaquePointer?
        guard sqlite3_open(file.path, &connection) == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw CocoaError(.fileWriteUnknown)
        }
        db = connection
        sqlite3_busy_timeout(connection, 3000)
        let schema = """
        CREATE TABLE IF NOT EXISTS jobs(
          sequence INTEGER PRIMARY KEY, scope TEXT NOT NULL, asset TEXT NOT NULL,
          state TEXT NOT NULL, UNIQUE(scope, asset)
        );
        CREATE INDEX IF NOT EXISTS queue_order ON jobs(scope, state, sequence);
        """
        guard sqlite3_exec(connection, schema, nil, nil, nil) == SQLITE_OK else {
            sqlite3_close(connection)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    deinit { sqlite3_close(db) }

    private func execute(_ sql: String, _ values: [String] = []) throws -> [String] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (index, value) in ([scope] + values).enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient) == SQLITE_OK else {
                throw failure()
            }
        }
        var result: [String] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(String(cString: sqlite3_column_text(statement, 0)))
            case SQLITE_DONE: return result
            default: throw failure()
            }
        }
    }

    private func failure() -> NSError {
        NSError(domain: "BackupQueue", code: Int(sqlite3_errcode(db)),
                userInfo: [NSLocalizedDescriptionKey: "Cannot access the backup queue: " + String(cString: sqlite3_errmsg(db))])
    }

    private func transaction(_ action: () throws -> Void) throws {
        guard sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else { throw failure() }
        do {
            try action()
            guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw failure() }
        } catch {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    func count() throws -> Int {
        let rows = try execute("SELECT count(*) FROM jobs WHERE scope=?")
        return Int(rows[0]) ?? 0
    }

    func replace(with identifiers: [String]) throws {
        try transaction {
            _ = try execute("DELETE FROM jobs WHERE scope=?")
            for start in stride(from: 0, to: identifiers.count, by: 200) {
                let batch = Array(identifiers[start..<min(start + 200, identifiers.count)])
                let rows = batch.indices.map { "(?1,?\($0 + 2),'check')" }.joined(separator: ",")
                _ = try execute("INSERT OR IGNORE INTO jobs(scope,asset,state) VALUES " + rows, batch)
            }
        }
    }

    func recover() throws {
        _ = try execute("UPDATE jobs SET state='check' WHERE scope=? AND state IN ('sending','failed')")
    }

    func unchecked() throws -> [String] {
        try execute("SELECT asset FROM jobs WHERE scope=? AND state='check' ORDER BY sequence LIMIT 200")
    }

    func checked(_ batch: [String], missing: Set<String>) throws {
        try transaction {
            for id in batch {
                if missing.contains(id) {
                    _ = try execute("UPDATE jobs SET state='ready' WHERE scope=? AND asset=?", [id])
                } else {
                    try confirm(id)
                }
            }
        }
    }

    func claim() throws -> String? {
        guard let id = try execute("SELECT asset FROM jobs WHERE scope=? AND state='ready' ORDER BY sequence LIMIT 1").first
        else { return nil }
        _ = try execute("UPDATE jobs SET state='sending' WHERE scope=? AND asset=?", [id])
        return id
    }

    func confirm(_ id: String) throws {
        _ = try execute("DELETE FROM jobs WHERE scope=? AND asset=?", [id])
    }

    func confirmRecoveredUpload(_ id: String) throws {
        _ = try execute("DELETE FROM jobs WHERE scope=? AND asset=? AND state='sending'", [id])
    }

    func failed(_ id: String) throws {
        _ = try execute("UPDATE jobs SET state='failed' WHERE scope=? AND asset=?", [id])
    }
}
