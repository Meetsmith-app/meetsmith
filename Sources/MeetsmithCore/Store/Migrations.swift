import Foundation

enum Migrations {
    /// Each entry moves the file one version up. Never edit a shipped entry; append a new one.
    static let all: [String] = [core, extras, mail]

    static func run(on db: Database) throws {
        let current = db.userVersion
        guard current <= all.count else { throw DatabaseError(code: 1, message: tr("The database was created by a newer version of Meetsmith", "המסד נוצר בגרסה חדשה יותר של Meetsmith")) }
        for (index, script) in all.enumerated() where index >= current {
            try db.transaction {
                try db.execute(script)
                try db.execute("PRAGMA user_version=\(index + 1)")
            }
        }
    }

    private static let core = """
    CREATE TABLE note(id TEXT PRIMARY KEY, title TEXT NOT NULL, auto_title INTEGER NOT NULL, started REAL NOT NULL, ended REAL, updated REAL NOT NULL,
      event_id TEXT, series_id TEXT, meeting_key TEXT, event_json TEXT, personal_note TEXT NOT NULL DEFAULT '', keep_forever INTEGER NOT NULL DEFAULT 0,
      deleted_at REAL, transcript_deleted_at REAL, recovered INTEGER NOT NULL DEFAULT 0);
    CREATE INDEX note_started ON note(started);
    CREATE INDEX note_series ON note(series_id);
    CREATE TABLE note_attendee(note_id TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE, email TEXT NOT NULL, name TEXT NOT NULL, domain TEXT NOT NULL,
      is_self INTEGER NOT NULL, PRIMARY KEY(note_id, email));
    CREATE INDEX attendee_email ON note_attendee(email);
    CREATE INDEX attendee_domain ON note_attendee(domain);
    CREATE TABLE segment(id TEXT PRIMARY KEY, note_id TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE, channel TEXT NOT NULL, speaker TEXT,
      start REAL NOT NULL, end REAL NOT NULL, text TEXT NOT NULL);
    CREATE INDEX segment_note ON segment(note_id, start);
    CREATE TABLE summary(id TEXT PRIMARY KEY, note_id TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE, template_id TEXT NOT NULL, template_name TEXT NOT NULL,
      doc TEXT NOT NULL, edited INTEGER NOT NULL DEFAULT 0, created REAL NOT NULL);
    CREATE INDEX summary_note ON summary(note_id, created);
    CREATE TABLE source_link(summary_id TEXT NOT NULL REFERENCES summary(id) ON DELETE CASCADE, line_id TEXT NOT NULL,
      segment_id TEXT NOT NULL REFERENCES segment(id) ON DELETE CASCADE, PRIMARY KEY(summary_id, line_id, segment_id));
    CREATE INDEX source_segment ON source_link(segment_id);
    CREATE TABLE event(id TEXT PRIMARY KEY, calendar_id TEXT NOT NULL, start REAL NOT NULL, end REAL NOT NULL, json TEXT NOT NULL);
    CREATE INDEX event_start ON event(start);
    CREATE TABLE folder(id TEXT PRIMARY KEY, name TEXT NOT NULL, symbol TEXT NOT NULL, details TEXT NOT NULL, parent_id TEXT REFERENCES folder(id) ON DELETE SET NULL,
      favorite INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE folder_note(folder_id TEXT NOT NULL REFERENCES folder(id) ON DELETE CASCADE, note_id TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE,
      PRIMARY KEY(folder_id, note_id));
    CREATE TABLE folder_exclusion(folder_id TEXT NOT NULL REFERENCES folder(id) ON DELETE CASCADE, note_id TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE,
      PRIMARY KEY(folder_id, note_id));
    CREATE TABLE folder_rule(id TEXT PRIMARY KEY, folder_id TEXT NOT NULL REFERENCES folder(id) ON DELETE CASCADE, kind TEXT NOT NULL, value TEXT NOT NULL,
      label TEXT NOT NULL, UNIQUE(folder_id, kind, value));
    CREATE TABLE folder_file(id TEXT PRIMARY KEY, folder_id TEXT NOT NULL REFERENCES folder(id) ON DELETE CASCADE, name TEXT NOT NULL, text TEXT NOT NULL);
    CREATE TABLE template(id TEXT PRIMARY KEY, json TEXT NOT NULL);
    CREATE TABLE recipe(id TEXT PRIMARY KEY, name TEXT NOT NULL UNIQUE, deleted INTEGER NOT NULL DEFAULT 0, json TEXT NOT NULL);
    CREATE TABLE task(id TEXT PRIMARY KEY, note_id TEXT REFERENCES note(id) ON DELETE CASCADE, line_id TEXT, text TEXT NOT NULL, owner TEXT,
      done INTEGER NOT NULL DEFAULT 0, created REAL NOT NULL);
    CREATE TABLE setting(key TEXT PRIMARY KEY, value TEXT NOT NULL);
    CREATE TABLE fts_key(id INTEGER PRIMARY KEY, note_id TEXT NOT NULL, kind TEXT NOT NULL, ref TEXT NOT NULL, UNIQUE(note_id, kind, ref));
    CREATE INDEX fts_ref ON fts_key(ref);
    CREATE VIRTUAL TABLE fts USING fts5(note_id UNINDEXED, kind UNINDEXED, ref UNINDEXED, text, tokenize='unicode61 remove_diacritics 2');
    INSERT INTO fts(fts, rank) VALUES('secure-delete', 1);
    """

    private static let extras = """
    CREATE TABLE chat(id TEXT PRIMARY KEY, title TEXT NOT NULL, scope TEXT NOT NULL, updated REAL NOT NULL);
    CREATE TABLE chat_message(id TEXT PRIMARY KEY, chat_id TEXT NOT NULL REFERENCES chat(id) ON DELETE CASCADE, role TEXT NOT NULL, text TEXT NOT NULL,
      sources TEXT NOT NULL, recipe_name TEXT, created REAL NOT NULL);
    CREATE TABLE brief(event_id TEXT PRIMARY KEY, json TEXT NOT NULL);
    CREATE TABLE automation(id TEXT PRIMARY KEY, json TEXT NOT NULL);
    CREATE TABLE automation_run(automation_id TEXT NOT NULL, note_id TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE, error TEXT, at REAL NOT NULL,
      PRIMARY KEY(automation_id, note_id));
    CREATE TABLE note_image(id TEXT PRIMARY KEY, note_id TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE, at REAL NOT NULL, file TEXT NOT NULL);
    CREATE TABLE note_link(note_id TEXT NOT NULL REFERENCES note(id) ON DELETE CASCADE, url TEXT NOT NULL, PRIMARY KEY(note_id, url));
    CREATE TABLE vocabulary(id TEXT PRIMARY KEY, term TEXT NOT NULL UNIQUE, replacement TEXT);
    CREATE TABLE hidden_term(term TEXT PRIMARY KEY);
    """

    /// Short notes from mail threads about a meeting, used only by MailContext.
    private static let mail = """
    CREATE TABLE IF NOT EXISTS mail_context(note_id TEXT PRIMARY KEY REFERENCES note(id) ON DELETE CASCADE, json TEXT NOT NULL);
    """
}
