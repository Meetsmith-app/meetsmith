import Foundation

/// All persistent state. Synchronous and thread-safe; every method is one short SQLite call or transaction.
public final class Store: Sendable {
    public let db: Database
    public let home: URL

    public static var defaultHome: URL {
        if let override = ProcessInfo.processInfo.environment["MEETSMITH_HOME"], !override.isEmpty { return URL(fileURLWithPath: override, isDirectory: true) }
        return URL.applicationSupportDirectory.appending(path: "Meetsmith", directoryHint: .isDirectory)
    }

    public init(home: URL, readOnly: Bool = false) throws {
        self.home = home
        if readOnly {
            db = try Database(path: home.appending(path: "meetsmith.sqlite").path, readOnly: true)
            return
        }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        db = try Database(path: home.appending(path: "meetsmith.sqlite").path)
        try Migrations.run(on: db)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: home.appending(path: "meetsmith.sqlite").path)
        try seedLibrary()
    }

    public var imagesFolder: URL { home.appending(path: "images", directoryHint: .isDirectory) }
    public var spoolFolder: URL { home.appending(path: "recovery", directoryHint: .isDirectory) }

    static func encode(_ value: some Encodable) throws -> String { String(decoding: try JSONEncoder().encode(value), as: UTF8.self) }
    static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T { try JSONDecoder().decode(type, from: Data(json.utf8)) }

    // MARK: Settings

    public func setting(_ key: String) throws -> String? {
        try db.query("SELECT value FROM setting WHERE key=?", key) { $0.string(0) }.first
    }
    public func setSetting(_ key: String, _ value: String?) throws {
        if let value { try db.run("INSERT INTO setting VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", key, value) } else { try db.run("DELETE FROM setting WHERE key=?", key) }
    }
    public func loadSettings() -> AppSettings {
        (try? setting("app")).flatMap { $0 }.flatMap { try? Self.decode(AppSettings.self, $0) } ?? AppSettings()
    }
    public func save(_ settings: AppSettings) throws { try setSetting("app", try Self.encode(settings)) }

    // MARK: Full-text index

    func index(_ kind: String, note: String, ref: String, text: String) throws {
        try unindex("note_id=? AND kind=? AND ref=?", note, kind, ref)
        let normalized = HebrewText.normalize(text)
        guard !normalized.isEmpty else { return }
        try db.run("INSERT INTO fts_key(note_id,kind,ref) VALUES(?,?,?)", note, kind, ref)
        try db.run("INSERT INTO fts(rowid,note_id,kind,ref,text) VALUES(last_insert_rowid(),?,?,?,?)", note, kind, ref, normalized)
    }

    /// Full-text rows can only be found quickly by row number, so `fts_key` remembers it. `condition` is a fixed string from this module.
    func unindex(_ condition: String, _ values: String...) throws {
        for id in try db.query("SELECT id FROM fts_key WHERE \(condition)", values, map: { $0.int(0) }) {
            try db.run("DELETE FROM fts WHERE rowid=?", id)
            try db.run("DELETE FROM fts_key WHERE id=?", id)
        }
    }

    // MARK: Everything at once

    /// Removes every file in the app folder. The store cannot be used afterwards.
    public func eraseEverything() throws {
        db.close()
        for item in try FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil) {
            try FileManager.default.removeItem(at: item)
        }
    }

    public func databaseBytes() -> Int {
        ["meetsmith.sqlite", "meetsmith.sqlite-wal"].reduce(0) { total, name in
            total + (((try? FileManager.default.attributesOfItem(atPath: home.appending(path: name).path))?[.size] as? Int) ?? 0)
        }
    }

    private func seedLibrary() throws {
        for template in Library.templates where try db.query("SELECT 1 FROM template WHERE id=?", template.id, map: { _ in 1 }).isEmpty { try save(template) }
        for recipe in Library.recipes where try db.query("SELECT 1 FROM recipe WHERE id=?", recipe.id, map: { _ in 1 }).isEmpty { try? save(recipe) }
    }
}
