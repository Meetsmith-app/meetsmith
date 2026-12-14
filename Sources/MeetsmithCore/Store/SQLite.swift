import Foundation
import SQLite3

public struct DatabaseError: Error, LocalizedError, Sendable {
    public let code: Int32
    public let message: String
    public var errorDescription: String? { tr("Database error \(code): \(message)", "שגיאת מסד נתונים \(code): \(message)") }
}

public protocol SQLValue: Sendable {}
extension String: SQLValue {}
extension Int: SQLValue {}
extension Double: SQLValue {}
extension Bool: SQLValue {}
extension Date: SQLValue {}

public struct Row {
    fileprivate let statement: OpaquePointer
    public func string(_ index: Int32) -> String { sqlite3_column_text(statement, index).map { String(cString: $0) } ?? "" }
    public func optString(_ index: Int32) -> String? { isNull(index) ? nil : string(index) }
    public func int(_ index: Int32) -> Int { Int(sqlite3_column_int64(statement, index)) }
    public func double(_ index: Int32) -> Double { sqlite3_column_double(statement, index) }
    public func bool(_ index: Int32) -> Bool { int(index) != 0 }
    public func date(_ index: Int32) -> Date { Date(timeIntervalSince1970: double(index)) }
    public func optDate(_ index: Int32) -> Date? { isNull(index) ? nil : date(index) }
    private func isNull(_ index: Int32) -> Bool { sqlite3_column_type(statement, index) == SQLITE_NULL }
}

/// One connection guarded by a recursive lock, so a transaction body may call other store methods.
// ponytail: one global lock; a reader pool if long searches ever block typing
public final class Database: @unchecked Sendable {
    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()
    private var depth = 0
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(path: String, readOnly: Bool = false) throws {
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(path, &handle, flags, nil)
        guard code == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(handle)
            throw DatabaseError(code: code, message: message)
        }
        sqlite3_busy_timeout(handle, 5000)
        if readOnly {
            try execute("PRAGMA query_only=ON")
        } else {
            try execute("PRAGMA auto_vacuum=INCREMENTAL")
            try execute("PRAGMA journal_mode=WAL")
            try execute("PRAGMA secure_delete=ON")
            try execute("PRAGMA foreign_keys=ON")
            try execute("PRAGMA synchronous=FULL")
        }
    }

    deinit { sqlite3_close_v2(handle) }

    public func close() {
        lock.withLock { sqlite3_close_v2(handle); handle = nil }
    }

    /// Runs a script with no parameters (used by migrations).
    public func execute(_ script: String) throws {
        try lock.withLock {
            guard let handle else { throw DatabaseError(code: SQLITE_MISUSE, message: "closed") }
            let code = sqlite3_exec(handle, script, nil, nil, nil)
            guard code == SQLITE_OK else { throw failure(code) }
        }
    }

    public func run(_ sql: String, _ values: (any SQLValue)?...) throws { try query(sql, values) { _ in } }

    public func query<T>(_ sql: String, _ values: (any SQLValue)?..., map: (Row) throws -> T) throws -> [T] { try query(sql, values, map: map) }

    @discardableResult
    public func query<T>(_ sql: String, _ values: [(any SQLValue)?], map: (Row) throws -> T) throws -> [T] {
        try lock.withLock {
            guard let handle else { throw DatabaseError(code: SQLITE_MISUSE, message: "closed") }
            var statement: OpaquePointer?
            let prepared = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
            guard prepared == SQLITE_OK, let statement else { throw failure(prepared) }
            defer { sqlite3_finalize(statement) }
            for (offset, value) in values.enumerated() { bind(value, to: statement, at: Int32(offset + 1)) }
            var rows: [T] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW: rows.append(try map(Row(statement: statement)))
                case SQLITE_DONE: return rows
                case let code: throw failure(code)
                }
            }
        }
    }

    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try lock.withLock {
            if depth > 0 { return try body() }
            try execute("BEGIN IMMEDIATE")
            depth += 1
            defer { depth -= 1 }
            do {
                let result = try body()
                try execute("COMMIT")
                return result
            } catch {
                try? execute("ROLLBACK")
                throw error
            }
        }
    }

    public var userVersion: Int { (try? query("PRAGMA user_version", []) { $0.int(0) }.first) ?? 0 }

    /// Returns freed pages to the disk and empties the write-ahead log, so deleted text is gone from both files.
    public func releaseFreedPages() throws {
        try query("PRAGMA incremental_vacuum", []) { _ in }
        try query("PRAGMA wal_checkpoint(TRUNCATE)", []) { _ in }
    }

    private func bind(_ value: (any SQLValue)?, to statement: OpaquePointer, at index: Int32) {
        switch value {
        case let text as String: sqlite3_bind_text(statement, index, text, -1, Self.transient)
        case let number as Int: sqlite3_bind_int64(statement, index, Int64(number))
        case let number as Double: sqlite3_bind_double(statement, index, number)
        case let flag as Bool: sqlite3_bind_int(statement, index, flag ? 1 : 0)
        case let date as Date: sqlite3_bind_double(statement, index, date.timeIntervalSince1970)
        default: sqlite3_bind_null(statement, index)
        }
    }

    private func failure(_ code: Int32) -> DatabaseError {
        DatabaseError(code: code, message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "closed")
    }
}
