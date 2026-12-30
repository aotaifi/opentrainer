import Foundation
import SQLite3

public struct DatabaseError: Error, LocalizedError {
    public let message: String
    public var errorDescription: String? { "Speichern fehlgeschlagen: \(message)" }
}

/// A small durable document store: (kind, id) → JSON. Every write is on disk before it returns.
final class Database {
    private var handle: OpaquePointer?

    init(url: URL?) throws {
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        guard sqlite3_open(url?.path ?? ":memory:", &handle) == SQLITE_OK else { throw failure() }
        sqlite3_busy_timeout(handle, 3000)
        try execute("PRAGMA journal_mode=WAL")
        try execute("PRAGMA synchronous=FULL")
        try execute("CREATE TABLE IF NOT EXISTS docs(kind TEXT NOT NULL, id TEXT NOT NULL, json BLOB NOT NULL, PRIMARY KEY(kind, id)) WITHOUT ROWID")
    }

    deinit { sqlite3_close_v2(handle) }

    private func failure() -> DatabaseError {
        DatabaseError(message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unbekannt")
    }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do { try body(); try execute("COMMIT") } catch { try? execute("ROLLBACK"); throw error }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func run(_ sql: String, _ binds: [Data], row: ((OpaquePointer) -> Void)? = nil) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (i, data) in binds.enumerated() {
            let ok = data.withUnsafeBytes { p in
                i < 2 ? sqlite3_bind_text(statement, Int32(i + 1), p.bindMemory(to: CChar.self).baseAddress, Int32(data.count), Self.transient)
                      : sqlite3_bind_blob(statement, Int32(i + 1), p.baseAddress, Int32(data.count), Self.transient)
            }
            guard ok == SQLITE_OK else { throw failure() }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row?(statement)
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }

    func put(kind: String, id: String, json: Data) throws {
        try run("INSERT INTO docs(kind,id,json) VALUES(?,?,?) ON CONFLICT(kind,id) DO UPDATE SET json=excluded.json",
                [Data(kind.utf8), Data(id.utf8), json])
    }

    func delete(kind: String, id: String) throws {
        try run("DELETE FROM docs WHERE kind=? AND id=?", [Data(kind.utf8), Data(id.utf8)])
    }

    func all(kind: String) throws -> [Data] {
        var out: [Data] = []
        try run("SELECT json FROM docs WHERE kind=?", [Data(kind.utf8)]) { s in
            let count = Int(sqlite3_column_bytes(s, 0))
            out.append(sqlite3_column_blob(s, 0).map { Data(bytes: $0, count: count) } ?? Data())
        }
        return out
    }
}
