import Foundation

extension Store {
    private static let noteColumns = "note.id,title,auto_title,started,ended,updated,event_json,personal_note,keep_forever,deleted_at,transcript_deleted_at,recovered,meeting_key"

    private static func note(_ row: Row) -> Note {
        var note = Note(id: row.string(0), title: row.string(1), titleIsAutomatic: row.bool(2), started: row.date(3), ended: row.optDate(4),
                        event: row.optString(6).flatMap { try? decode(CalendarEvent.self, $0) }, personalNote: row.string(7),
                        keepForever: row.bool(8), recovered: row.bool(11), meetingKey: row.optString(12))
        note.updated = row.date(5); note.deletedAt = row.optDate(9); note.transcriptDeletedAt = row.optDate(10)
        return note
    }

    public func save(_ note: Note, now: Date = Date()) throws {
        try db.transaction {
            try db.query("""
            INSERT INTO note(id,title,auto_title,started,ended,updated,event_id,series_id,meeting_key,event_json,personal_note,keep_forever,deleted_at,transcript_deleted_at,recovered)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET title=excluded.title,auto_title=excluded.auto_title,started=excluded.started,ended=excluded.ended,
            updated=excluded.updated,event_id=excluded.event_id,series_id=excluded.series_id,meeting_key=excluded.meeting_key,event_json=excluded.event_json,
            personal_note=excluded.personal_note,keep_forever=excluded.keep_forever,deleted_at=excluded.deleted_at,transcript_deleted_at=excluded.transcript_deleted_at,recovered=excluded.recovered
            """, [note.id, note.title, note.titleIsAutomatic, note.started, note.ended, now, note.event?.id, note.event?.seriesID, note.meetingKey,
                  try note.event.map { try Self.encode($0) }, note.personalNote, note.keepForever, note.deletedAt, note.transcriptDeletedAt, note.recovered]) { _ in }
            try db.run("DELETE FROM note_attendee WHERE note_id=?", note.id)
            for attendee in note.event?.attendees ?? [] where !attendee.email.isEmpty {
                try db.run("INSERT OR IGNORE INTO note_attendee VALUES(?,?,?,?,?)", note.id, attendee.email, attendee.name, attendee.domain, attendee.isSelf)
            }
            try index("title", note: note.id, ref: "", text: note.title)
            try index("note", note: note.id, ref: "", text: note.personalNote)
            try index("people", note: note.id, ref: "", text: (note.event?.others ?? []).map { "\($0.name) \($0.email)" }.joined(separator: " "))
            try applyFolderRules(to: note)
        }
    }

    public func note(_ id: String) throws -> Note? {
        try db.query("SELECT \(Self.noteColumns) FROM note WHERE id=?", id, map: Self.note).first
    }

    public func notes(includeTrash: Bool = false) throws -> [Note] {
        try db.query("SELECT \(Self.noteColumns) FROM note \(includeTrash ? "" : "WHERE deleted_at IS NULL") ORDER BY started DESC", [], map: Self.note)
    }

    public func notes(inFolder id: String) throws -> [Note] {
        try db.query("""
        WITH RECURSIVE tree(id) AS (SELECT ? UNION SELECT folder.id FROM folder JOIN tree ON folder.parent_id=tree.id)
        SELECT \(Self.noteColumns) FROM note WHERE deleted_at IS NULL AND id IN (SELECT note_id FROM folder_note WHERE folder_id IN tree) ORDER BY started DESC
        """, id, map: Self.note)
    }

    public func notes(withPerson email: String) throws -> [Note] {
        try db.query("SELECT \(Self.noteColumns) FROM note JOIN note_attendee a ON a.note_id=note.id WHERE a.email=? AND deleted_at IS NULL ORDER BY started DESC", email.lowercased(), map: Self.note)
    }

    public func notes(withCompany domain: String) throws -> [Note] {
        try db.query("SELECT \(Self.noteColumns) FROM note WHERE deleted_at IS NULL AND id IN (SELECT note_id FROM note_attendee WHERE domain=? AND is_self=0) ORDER BY started DESC", domain, map: Self.note)
    }

    /// Earlier notes of the same series, or with at least one shared guest.
    public func earlierNotes(relatedTo event: CalendarEvent, limit: Int = 5) throws -> [Note] {
        let emails = Set(event.others.map(\.email).filter { !$0.isEmpty })
        return try Array(notes().filter { note in
            guard note.started < event.start, note.event?.id != event.id else { return false }
            if let series = event.seriesID, note.event?.seriesID == series { return true }
            return !(emails.isDisjoint(with: (note.event?.others ?? []).map(\.email)))
        }.prefix(limit))
    }

    // MARK: Trash

    public func moveToTrash(_ id: String, now: Date = Date()) throws { try db.run("UPDATE note SET deleted_at=? WHERE id=?", now, id) }
    public func restore(_ id: String) throws { try db.run("UPDATE note SET deleted_at=NULL WHERE id=?", id) }
    public func trash() throws -> [Note] {
        try db.query("SELECT \(Self.noteColumns) FROM note WHERE deleted_at IS NOT NULL ORDER BY deleted_at DESC", [], map: Self.note)
    }

    public func deleteForever(_ id: String) throws {
        let files = try images(noteID: id).map(\.file)
        try db.transaction {
            try unindex("note_id=?", id)
            try db.run("DELETE FROM note WHERE id=?", id)
        }
        for file in files { try? FileManager.default.removeItem(at: imagesFolder.appending(path: file)) }
        try db.releaseFreedPages()
    }

    @discardableResult
    public func purgeTrash(now: Date, days: Int = 30) throws -> Int {
        let expired = try trash().filter { ($0.deletedAt ?? now).addingTimeInterval(Double(days) * 86400) <= now }
        for note in expired { try deleteForever(note.id) }
        return expired.count
    }

    // MARK: People and companies

    public func people() throws -> [Person] {
        try db.query("""
        SELECT a.email, MAX(a.name), COUNT(*), MAX(n.started) FROM note_attendee a JOIN note n ON n.id=a.note_id
        WHERE a.is_self=0 AND n.deleted_at IS NULL GROUP BY a.email ORDER BY MAX(n.started) DESC
        """, []) { Person(email: $0.string(0), name: $0.string(1), noteCount: $0.int(2), lastMet: $0.optDate(3)) }
    }

    public func people(inFolder id: String) throws -> [Person] {
        var found: [String: Person] = [:]
        for note in try notes(inFolder: id) {
            for guest in note.event?.others ?? [] where !guest.email.isEmpty {
                var person = found[guest.email] ?? Person(email: guest.email, name: guest.name, noteCount: 0, lastMet: note.started)
                person.noteCount += 1
                found[guest.email] = person
            }
        }
        return found.values.sorted { ($0.noteCount, $1.email) > ($1.noteCount, $0.email) }
    }

    public func companies() throws -> [Company] {
        try db.query("""
        SELECT a.domain, COUNT(DISTINCT a.note_id), MAX(n.started) FROM note_attendee a JOIN note n ON n.id=a.note_id
        WHERE a.is_self=0 AND a.domain<>'' AND n.deleted_at IS NULL
          AND a.domain NOT IN (SELECT domain FROM note_attendee WHERE is_self=1) GROUP BY a.domain ORDER BY MAX(n.started) DESC
        """, []) { Company(domain: $0.string(0), noteCount: $0.int(1), lastMet: $0.optDate(2)) }
            .filter { !Company.publicMailDomains.contains($0.domain) }
    }

    // MARK: Pictures and links seen in a meeting

    public struct NoteImage: Sendable, Hashable, Identifiable { public let id: String; public let at: Date; public let file: String }

    public func addImage(noteID: String, at: Date, data: Data) throws {
        try FileManager.default.createDirectory(at: imagesFolder, withIntermediateDirectories: true)
        let id = UUID().uuidString, file = "\(id).jpg"
        try data.write(to: imagesFolder.appending(path: file), options: .atomic)
        try db.run("INSERT INTO note_image VALUES(?,?,?,?)", id, noteID, at, file)
    }
    public func images(noteID: String) throws -> [NoteImage] {
        try db.query("SELECT id,at,file FROM note_image WHERE note_id=? ORDER BY at", noteID) { NoteImage(id: $0.string(0), at: $0.date(1), file: $0.string(2)) }
    }
    public func addLink(noteID: String, url: String) throws { try db.run("INSERT OR IGNORE INTO note_link VALUES(?,?)", noteID, url) }
    public func links(noteID: String) throws -> [String] { try db.query("SELECT url FROM note_link WHERE note_id=?", noteID) { $0.string(0) } }
}
