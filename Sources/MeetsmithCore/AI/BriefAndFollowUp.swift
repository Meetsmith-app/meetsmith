import Foundation

public struct Brief: Codable, Sendable, Hashable {
    public enum State: String, Codable, Sendable { case waiting, writing, ready, failed, noHistory }
    public struct OpenItem: Codable, Sendable, Hashable, Identifiable { public var id: String; public var text: String; public var noteID: String; public var noteTitle: String; public var date: Date }
    public var eventID: String
    public var state: State
    public var openItems: [OpenItem]
    public var text: String
    public var sources: [ChatSource]
    public var error: String?
    public var created: Date
    public static func writing(_ eventID: String, openItems: [OpenItem]) -> Brief { Brief(eventID: eventID, state: .writing, openItems: openItems, text: "", sources: [], created: Date()) }
}

public struct BriefService: Sendable {
    private let store: Store
    private let engine: (any LLMEngine)?
    public init(store: Store, engine: (any LLMEngine)?) { self.store = store; self.engine = engine }

    /// What is still open comes straight from our own records, so it is there even when the model is not available.
    public func openItems(for event: CalendarEvent) throws -> [Brief.OpenItem] {
        let related = try store.earlierNotes(relatedTo: event)
        let titles = Dictionary(related.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return try store.tasks().filter { !$0.done }.compactMap { task in
            guard let id = task.noteID, let note = titles[id] else { return nil }
            return Brief.OpenItem(id: task.id, text: task.owner.map { "\(task.text) (\($0))" } ?? task.text, noteID: id, noteTitle: note.displayTitle, date: note.started)
        }
    }

    public func make(for event: CalendarEvent, model: String, now: Date, progress: @Sendable (String) -> Void = { _ in }) async throws -> Brief {
        let related = try store.earlierNotes(relatedTo: event)
        var brief = Brief(eventID: event.id, state: .writing, openItems: try openItems(for: event), text: "", sources: [], created: now)
        guard !related.isEmpty else { brief.state = .noHistory; try store.save(brief); return brief }
        guard let engine else { brief.state = .ready; try store.save(brief); return brief }
        try store.save(brief)
        var blocks: [String] = []
        for note in related {
            let text = try store.summaries(noteID: note.id).last?.plainText ?? store.segments(noteID: note.id).prefix(80).map(\.text).joined(separator: " ")
            guard !text.isEmpty else { continue }
            let number = brief.sources.count + 1
            brief.sources.append(ChatSource(number: number, noteID: note.id, title: note.displayTitle, segmentID: nil, excerpt: String(text.prefix(160))))
            blocks.append("[\(number)] \(note.displayTitle), \(Clock.shortDate(note.started))\n\(text)")
        }
        let system = tr("""
        You prepare the user for an upcoming meeting. \(PromptText.dataRule) Write in English, at most six short lines: what was discussed lately, what is still open, and what is worth raising.
        After each line, give the source number in square brackets. Don't write anything that isn't in the sources.
        """, """
        אתה מכין את המשתמש לפגישה קרובה. \(PromptText.dataRule) כתוב בעברית עד שש שורות קצרות: על מה דובר לאחרונה, מה נשאר פתוח, ומה כדאי להעלות.
        ציין אחרי כל שורה את מספר המקור בסוגריים מרובעים. אל תכתוב דבר שלא מופיע במקורות.
        """)
        let prompt = tr("The meeting: \(event.title), \(Clock.longDate(event.start)). Attendees: \(event.others.map(\.displayName).joined(separator: ", "))\n\n", "הפגישה: \(event.title), \(Clock.longDate(event.start)). משתתפים: \(event.others.map(\.displayName).joined(separator: ", "))\n\n") + PromptText.wrap("sources", blocks.joined(separator: "\n\n"))
        do {
            var text = ""
            for try await piece in engine.stream(LLMRequest(system: system, prompt: prompt, model: model, maxTokens: 2000)) { text += piece; progress(text) }
            let answer = ChatService.resolve(text, sources: brief.sources)
            brief.text = answer.text; brief.sources = answer.sources; brief.state = .ready
        } catch {
            brief.state = .failed; brief.error = error.localizedDescription
        }
        try store.save(brief)
        return brief
    }
}

extension Store {
    public func save(_ brief: Brief) throws { try db.run("INSERT OR REPLACE INTO brief VALUES(?,?)", brief.eventID, try Self.encode(brief)) }
    public func brief(eventID: String) throws -> Brief? { try db.query("SELECT json FROM brief WHERE event_id=?", eventID) { try Self.decode(Brief.self, $0.string(0)) }.first }
}

public struct FollowUpDraft: Sendable, Equatable {
    public var recipients: [String]
    public var subject: String
    public var body: String
    /// Opens a new message in the default mail app. Sending stays with the user.
    public var mailtoURL: URL? {
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = recipients.joined(separator: ",")
        parts.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        return parts.url
    }
}

public enum FollowUpWriter {
    public static func recipients(_ note: Note) -> [String] { (note.event?.others ?? []).map(\.email).filter { !$0.isEmpty } }

    /// Draft from the summary alone; always available.
    public static func basic(note: Note, summary: Summary, profile: Profile) -> FollowUpDraft {
        var lines = [tr("Hi,", "שלום,"), "", tr("Thanks for the meeting. Here are the main points:", "תודה על הפגישה. אלה הדברים העיקריים:")]
        lines += summary.sections.prefix(4).compactMap { section in section.lines.first.map { "• \(section.heading): \($0.text)" } }
        if !summary.actions.isEmpty { lines += ["", tr("Next steps:", "מה הלאה:")] + summary.actions.map { "• \($0.action)" + ($0.owner.map { " (\($0))" } ?? "") } }
        lines += ["", profile.name.isEmpty ? tr("Thanks", "תודה") : profile.name]
        return FollowUpDraft(recipients: recipients(note), subject: tr("Following up: \(note.displayTitle)", "המשך לפגישה: \(note.displayTitle)"), body: lines.joined(separator: "\n"))
    }

    public static func write(note: Note, summary: Summary, profile: Profile, samples: [String], engine: any LLMEngine, model: String) async throws -> FollowUpDraft {
        var draft = basic(note: note, summary: summary, profile: profile)
        let system = tr("""
        Write a short, natural follow-up email after a meeting, in English, in the user's own first person\(profile.name.isEmpty ? "" : " (\(profile.name))"). \(PromptText.dataRule)
        Don't invent details and don't add a subject line. Return only the email body, as plain text with no formatting marks. \(samples.isEmpty ? "" : "Match the writing style of the examples.")
        """, """
        כתוב מייל המשך קצר וטבעי אחרי פגישה, בעברית, בגוף ראשון של המשתמש\(profile.name.isEmpty ? "" : " (\(profile.name))"). \(PromptText.dataRule)
        אל תמציא פרטים ואל תוסיף נושא. החזר רק את גוף המייל, כטקסט רגיל בלי סימני עיצוב. \(samples.isEmpty ? "" : "חקה את סגנון הכתיבה שבדוגמאות.")
        """)
        let prompt = PromptText.wrap("summary", "\(note.displayTitle)\n\(summary.plainText)") + (samples.isEmpty ? "" : "\n\n" + PromptText.wrap("style_examples", samples.joined(separator: "\n---\n")))
        let body = try await engine.complete(LLMRequest(system: system, prompt: prompt, model: model, maxTokens: 2000)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { throw LLMError.badAnswer }
        draft.body = body
        return draft
    }
}
