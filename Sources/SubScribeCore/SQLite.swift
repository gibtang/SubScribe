import Foundation
import SQLite3

/// Minimal read-only SQLite access for cookie jars. Queries run against a
/// private temp copy; the browser's original database is never opened for
/// writing and never locked.
enum SQLite {
    /// Tries a plain read-only open first; WAL databases fall back to
    /// immutable=1, which needs no checkpoint.
    static func rows(inFile path: String, query: String) -> [[String?]] {
        run(path: path, uri: nil, query: query)
            ?? run(path: path, uri: "file://\(path)?immutable=1", query: query)
            ?? []
    }

    private static func run(path: String, uri: String?, query: String) -> [[String?]]? {
        var db: OpaquePointer?
        let flags = uri != nil ? SQLITE_OPEN_READONLY | SQLITE_OPEN_URI : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(uri ?? path, &db, flags, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            sqlite3_finalize(stmt)
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        var out: [[String?]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            var row: [String?] = []
            for i in 0..<sqlite3_column_count(stmt) {
                row.append(sqlite3_column_text(stmt, i).map { String(cString: $0) })
            }
            out.append(row)
        }
        return out
    }
}
