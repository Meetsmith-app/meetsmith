import Foundation

public struct SearchFilter: Sendable, Equatable {
    public var person: String?
    public var company: String?
    public var from: Date?
    public var to: Date?
    public init(person: String? = nil, company: String? = nil, from: Date? = nil, to: Date? = nil) {
        self.person = person; self.company = company; self.from = from; self.to = to
    }
}

public struct SearchHit: Sendable, Hashable, Identifiable {
    public var noteID: String
    public var title: String
    public var started: Date
    public var kind: String
    public var snippet: String
    public var id: String { noteID }
    public var kindLabel: String {
        switch kind { case "title": tr("Heading", "כותרת"); case "summary": tr("Summary", "סיכום"); case "note": tr("Personal note", "פתק אישי"); case "people": tr("Attendees", "משתתפים"); default: tr("Transcript", "תמלול") }
    }
}

extension Store {
    /// One hit per note, best match first. Trash is never searched.
    public func search(_ query: String, filter: SearchFilter = SearchFilter(), limit: Int = 50) throws -> [SearchHit] {
        guard let expression = HebrewText.searchExpression(query) else { return [] }
        var sql = """
        SELECT fts.note_id, note.title, note.started, fts.kind, snippet(fts, 3, '', '', '…', 14),
          bm25(fts) * CASE fts.kind WHEN 'title' THEN 6 WHEN 'people' THEN 4 WHEN 'summary' THEN 2 WHEN 'note' THEN 2 ELSE 1 END AS score
        FROM fts JOIN note ON note.id=fts.note_id WHERE fts MATCH ? AND note.deleted_at IS NULL
        """
        var values: [(any SQLValue)?] = [expression]
        if let person = filter.person { sql += " AND fts.note_id IN (SELECT note_id FROM note_attendee WHERE email=?)"; values.append(person.lowercased()) }
        if let company = filter.company { sql += " AND fts.note_id IN (SELECT note_id FROM note_attendee WHERE domain=?)"; values.append(company.lowercased()) }
        if let from = filter.from { sql += " AND note.started>=?"; values.append(from) }
        if let to = filter.to { sql += " AND note.started<=?"; values.append(to) }
        sql += " ORDER BY score LIMIT 400"
        var seen: Set<String> = []
        return Array(try db.query(sql, values) { SearchHit(noteID: $0.string(0), title: $0.string(1), started: $0.date(2), kind: $0.string(3), snippet: $0.string(4).replacingOccurrences(of: "\n", with: " ")) }
            .filter { seen.insert($0.noteID).inserted }.prefix(limit))
    }

    /// Transcript segments that mention words of a question, best first.
    func passages(for question: String, noteIDs: Set<String>, limit: Int) throws -> [Segment] {
        guard !noteIDs.isEmpty, let expression = HebrewText.questionExpression(question) else { return [] }
        let hits = try db.query("SELECT note_id, ref FROM fts WHERE fts MATCH ? AND kind='transcript' ORDER BY bm25(fts) LIMIT 2000", expression) { ($0.string(0), $0.string(1)) }
        return try hits.filter { noteIDs.contains($0.0) }.prefix(limit).flatMap { try segments(ids: [$0.1]) }
    }

    /// Notes ranked by how well any of their text answers a question.
    func notesMatching(question: String, noteIDs: Set<String>, limit: Int) throws -> [String] {
        guard let expression = HebrewText.questionExpression(question) else { return [] }
        var seen: Set<String> = []
        return Array(try db.query("SELECT note_id FROM fts WHERE fts MATCH ? ORDER BY bm25(fts) LIMIT 4000", expression) { $0.string(0) }
            .filter { noteIDs.contains($0) && seen.insert($0).inserted }.prefix(limit))
    }
}
