import Foundation

extension Store {
    private static func segment(_ row: Row) -> Segment {
        Segment(id: row.string(0), noteID: row.string(1), channel: Channel(rawValue: row.string(2)) ?? .others, speaker: row.optString(3),
                start: row.double(4), end: row.double(5), text: row.string(6))
    }

    public func add(_ segments: [Segment]) throws {
        try db.transaction {
            for item in segments {
                try db.run("INSERT OR REPLACE INTO segment VALUES(?,?,?,?,?,?,?)", item.id, item.noteID, item.channel.rawValue, item.speaker, item.start, item.end, item.text)
                try index("transcript", note: item.noteID, ref: item.id, text: item.text)
            }
        }
    }

    public func segments(noteID: String) throws -> [Segment] {
        try db.query("SELECT id,note_id,channel,speaker,start,end,text FROM segment WHERE note_id=? ORDER BY start, channel", noteID, map: Self.segment)
    }

    public func segments(ids: [String]) throws -> [Segment] {
        try ids.flatMap { try db.query("SELECT id,note_id,channel,speaker,start,end,text FROM segment WHERE id=?", $0, map: Self.segment) }.sorted { $0.start < $1.start }
    }

    public func renameSpeaker(noteID: String, channel: Channel, from: String?, to: String) throws {
        let name: String? = to.trimmingCharacters(in: .whitespaces).isEmpty ? nil : to.trimmingCharacters(in: .whitespaces)
        try db.run("UPDATE segment SET speaker=? WHERE note_id=? AND channel=? AND speaker IS ?", name, noteID, channel.rawValue, from)
    }

    // MARK: Deletion

    public func deleteSegment(_ id: String) throws {
        try db.transaction {
            try unindex("ref=? AND kind='transcript'", id)
            try db.run("DELETE FROM segment WHERE id=?", id)
        }
        try db.releaseFreedPages()
    }

    /// Cuts chosen words out of one segment; an emptied segment is removed.
    public func deleteWords(_ words: String, inSegment id: String) throws {
        guard var target = try segments(ids: [id]).first else { return }
        target.text = target.text.replacingOccurrences(of: words, with: "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if target.text.isEmpty { try deleteSegment(id); return }
        try db.transaction {
            try db.run("UPDATE segment SET text=? WHERE id=?", target.text, id)
            try index("transcript", note: target.noteID, ref: id, text: target.text)
        }
        try db.releaseFreedPages()
    }

    /// Segments, their source links (by cascade) and their search rows go in one transaction; then pages are freed.
    public func deleteTranscript(noteID: String, now: Date = Date()) throws {
        try deleteTranscriptRows(noteID: noteID, now: now)
        try db.releaseFreedPages()
    }

    private func deleteTranscriptRows(noteID: String, now: Date) throws {
        try db.transaction {
            try unindex("note_id=? AND kind='transcript'", noteID)
            try db.run("DELETE FROM segment WHERE note_id=?", noteID)
            try db.run("UPDATE note SET transcript_deleted_at=? WHERE id=?", now, noteID)
            for var summary in try summaries(noteID: noteID) {
                summary.sections = summary.sections.map { section in
                    var section = section; section.lines = section.lines.map { SummaryLine(id: $0.id, text: $0.text) }; return section
                }
                summary.actions = summary.actions.map { ActionItem(id: $0.id, action: $0.action, owner: $0.owner, detail: $0.detail) }
                try save(summary)
            }
        }
    }

    /// Retention. `activatedAt` is when the user first had a limit; nothing is deleted in the week after it.
    @discardableResult
    public func applyRetention(_ policy: Retention, activatedAt: Date, now: Date, busyNoteIDs: Set<String> = []) throws -> Int {
        guard let seconds = policy.seconds, now >= activatedAt.addingTimeInterval(7 * 86400) else { return 0 }
        let expired = try notes(includeTrash: true).filter { note in
            !note.keepForever && note.transcriptDeletedAt == nil && !busyNoteIDs.contains(note.id)
                && (note.ended ?? note.started).addingTimeInterval(seconds) <= now
        }
        var count = 0
        for note in expired where try !segments(noteID: note.id).isEmpty {
            try deleteTranscriptRows(noteID: note.id, now: now)
            count += 1
        }
        if count > 0 { try db.releaseFreedPages() }
        return count
    }

    // MARK: Summaries

    private struct Document: Codable { var sections: [SummarySection]; var actions: [ActionItem] }

    public func save(_ summary: Summary) throws {
        try db.transaction {
            let doc = try Self.encode(Document(sections: summary.sections, actions: summary.actions))
            try db.run("""
            INSERT INTO summary VALUES(?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET template_id=excluded.template_id,template_name=excluded.template_name,doc=excluded.doc,edited=excluded.edited
            """, summary.id, summary.noteID, summary.templateID, summary.templateName, doc, summary.edited, summary.created)
            try db.run("DELETE FROM source_link WHERE summary_id=?", summary.id)
            for line in summary.allLines {
                for source in line.sources {
                    try db.run("INSERT OR IGNORE INTO source_link SELECT ?,?,id FROM segment WHERE id=?", summary.id, line.id, source)
                }
            }
            try index("summary", note: summary.noteID, ref: summary.id, text: summary.plainText)
        }
    }

    public func summaries(noteID: String) throws -> [Summary] {
        try db.query("SELECT id,note_id,template_id,template_name,doc,edited,created FROM summary WHERE note_id=? ORDER BY created", noteID) { row in
            let doc = try Self.decode(Document.self, row.string(4))
            return Summary(id: row.string(0), noteID: row.string(1), templateID: row.string(2), templateName: row.string(3),
                           sections: doc.sections, actions: doc.actions, edited: row.bool(5), created: row.date(6))
        }
    }

    public func deleteSummary(_ summary: Summary) throws {
        try db.transaction {
            try unindex("ref=? AND kind='summary'", summary.id)
            try db.run("DELETE FROM summary WHERE id=?", summary.id)
        }
    }

    public func sources(summaryID: String, lineID: String) throws -> [Segment] {
        try db.query("""
        SELECT s.id,s.note_id,s.channel,s.speaker,s.start,s.end,s.text FROM source_link l JOIN segment s ON s.id=l.segment_id
        WHERE l.summary_id=? AND l.line_id=? ORDER BY s.start
        """, summaryID, lineID, map: Self.segment)
    }
}
