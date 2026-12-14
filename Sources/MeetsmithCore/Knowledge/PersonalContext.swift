import Foundation

public struct PersonalContext: Codable, Sendable, Equatable {
    public struct Term: Codable, Sendable, Hashable, Identifiable { public var text: String; public var notes: Int; public var id: String { text } }
    public struct Contact: Codable, Sendable, Hashable, Identifiable { public var name: String; public var email: String; public var notes: Int; public var id: String { email } }
    public struct Day: Codable, Sendable, Hashable, Identifiable { public var date: Date; public var notes: Int; public var id: Date { date } }
    public var built: Date
    public var noteCount: Int
    public var terms: [Term]
    public var contacts: [Contact]
    public var activity: [Day]
    /// Written by the model when it is available.
    public var focus: [String] = []
    public var priorities: [String] = []
}

public enum ContextBuilder {
    public static let minimumNotes = 3

    /// A term belongs in the glossary once it came up in three different meetings.
    public static func build(store: Store, now: Date, calendar: Calendar = .current) throws -> PersonalContext {
        let notes = try store.notes()
        let hidden = try store.hiddenTerms()
        var counts: [String: Int] = [:]
        for note in notes {
            var words = Set(HebrewText.tokens(note.title + " " + note.personalNote))
            for summary in try store.summaries(noteID: note.id) { words.formUnion(HebrewText.tokens(summary.plainText)) }
            for segment in try store.segments(noteID: note.id) { words.formUnion(HebrewText.tokens(segment.text)) }
            // "בתקציב" and "התקציב" count as "תקציב" when the bare word is known to appear somewhere.
            for word in words where word.count >= 3 && !HebrewText.stopWords.contains(word) && !(word.first == tr(" and ", "ו") && HebrewText.stopWords.contains(String(word.dropFirst()))) && Int(word) == nil { counts[word, default: 0] += 1 }
        }
        var merged: [String: Int] = [:]
        for (word, count) in counts {
            let base = HebrewText.stripped(word).filter { counts[$0] != nil && !HebrewText.stopWords.contains($0) }.max { $0.count < $1.count } ?? word
            merged[base, default: 0] += count
        }
        let names = Set(try store.people().flatMap { HebrewText.tokens($0.name) })
        let terms = merged.filter { $0.value >= minimumNotes && !hidden.contains($0.key) && !names.contains($0.key) }
            .map { PersonalContext.Term(text: $0.key, notes: min($0.value, notes.count)) }.sorted { ($0.notes, $1.text) > ($1.notes, $0.text) }
        let contacts = try store.people().filter { !hidden.contains($0.email) }.sorted { $0.noteCount > $1.noteCount }.prefix(20)
            .map { PersonalContext.Contact(name: $0.displayName, email: $0.email, notes: $0.noteCount) }
        let today = calendar.startOfDay(for: now)
        let perDay = Dictionary(grouping: notes) { calendar.startOfDay(for: $0.started) }
        let activity = (0..<56).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.map { PersonalContext.Day(date: $0, notes: perDay[$0]?.count ?? 0) }
        return PersonalContext(built: now, noteCount: notes.count, terms: Array(terms.prefix(60)), contacts: Array(contacts), activity: activity)
    }

    public static func addFocus(to context: PersonalContext, store: Store, engine: any LLMEngine, model: String) async throws -> PersonalContext {
        let blocks = try store.notes().prefix(25).compactMap { note in try store.summaries(noteID: note.id).last.map { "\(note.displayTitle), \(Clock.shortDate(note.started))\n\($0.plainText.prefix(1500))" } }
        guard !blocks.isEmpty else { return context }
        let request = LLMRequest(system: tr("Describe the user's areas of work and priorities based on their meeting summaries. \(PromptText.dataRule) Return JSON only: {\"focus\":[\"up to 5 short lines\"],\"priorities\":[\"up to 5 short lines\"]}", "תאר את תחומי העיסוק וסדרי העדיפויות של המשתמש לפי סיכומי הפגישות שלו. \(PromptText.dataRule) החזר JSON בלבד: {\"focus\":[\"עד 5 שורות קצרות\"],\"priorities\":[\"עד 5 שורות קצרות\"]}"),
                                 prompt: PromptText.wrap("summaries", blocks.joined(separator: "\n\n")), model: model, maxTokens: 1500)
        guard let object = LooseJSON.object(in: try await engine.complete(request)) else { throw LLMError.badAnswer }
        var result = context
        result.focus = object["focus"] as? [String] ?? []
        result.priorities = object["priorities"] as? [String] ?? []
        return result
    }
}

extension Store {
    public func personalContext() throws -> PersonalContext? { try setting("context").flatMap { try? Self.decode(PersonalContext.self, $0) } }
    public func save(_ context: PersonalContext) throws { try setSetting("context", try Self.encode(context)) }

    /// Names and terms that help both recognition and spelling in the summary.
    public func spellingHints(event: CalendarEvent? = nil) throws -> [String] {
        var seen: Set<String> = []
        let all = try vocabulary().map(\.term) + (event?.others ?? []).map(\.name) + (personalContext()?.terms.prefix(40).map(\.text) ?? [])
        return all.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
