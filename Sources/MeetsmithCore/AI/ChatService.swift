import Foundation

public enum ChatScope: Codable, Sendable, Hashable {
    case note(String), folder(String), all, person(String), company(String), search(String)
}

public struct ChatSource: Codable, Sendable, Hashable, Identifiable {
    public var number: Int
    public var noteID: String
    public var title: String
    public var segmentID: String?
    public var excerpt: String
    public var id: Int { number }
    public init(number: Int, noteID: String, title: String, segmentID: String?, excerpt: String) { self.number = number; self.noteID = noteID; self.title = title; self.segmentID = segmentID; self.excerpt = excerpt }
}

public struct ChatMessage: Codable, Sendable, Hashable, Identifiable {
    public enum Role: String, Codable, Sendable { case user, assistant }
    public var id: String
    public var chatID: String
    public var role: Role
    public var text: String
    public var sources: [ChatSource]
    public var recipeName: String?
    public var created: Date
    public init(id: String = UUID().uuidString, chatID: String, role: Role, text: String, sources: [ChatSource] = [], recipeName: String? = nil, created: Date) {
        self.id = id; self.chatID = chatID; self.role = role; self.text = text; self.sources = sources; self.recipeName = recipeName; self.created = created
    }
}

public struct Chat: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var scope: ChatScope
    public var updated: Date
    public init(id: String = UUID().uuidString, title: String, scope: ChatScope, updated: Date) { self.id = id; self.title = title; self.scope = scope; self.updated = updated }
}

public struct ChatAttachment: Sendable, Hashable { public var name: String; public var text: String; public init(name: String, text: String) { self.name = name; self.text = text } }

public struct ChatAnswer: Sendable, Equatable { public var text: String; public var sources: [ChatSource]; public var found: Bool }

public struct ChatService: Sendable {
    public static var notFound: String { tr("Not found", "לא נמצא") }
    static let characterBudget = 220_000
    private let store: Store
    private let engine: any LLMEngine
    public init(store: Store, engine: any LLMEngine) { self.store = store; self.engine = engine }

    struct Context { var blocks: [String] = []; var sources: [ChatSource] = []; var summaryOnly: [String] = [] }

    public func notes(in scope: ChatScope) throws -> [Note] {
        switch scope {
        case .note(let id): try store.note(id).map { [$0] } ?? []
        case .folder(let id): try store.notes(inFolder: id)
        case .all: try store.notes()
        case .person(let email): try store.notes(withPerson: email)
        case .company(let domain): try store.notes(withCompany: domain)
        case .search(let query): try store.search(query).compactMap { try store.note($0.noteID) }
        }
    }

    /// A recipe reads every note of its scope; a question reads the notes that match it.
    func context(question: String, scope: ChatScope, recipe: Bool) throws -> Context {
        let all = try notes(in: scope)
        var context = Context(), used = 0
        func add(_ note: Note, segment: Segment?, label: String, text: String) {
            guard !text.isEmpty, used + text.count < Self.characterBudget else { return }
            let number = context.sources.count + 1
            context.sources.append(ChatSource(number: number, noteID: note.id, title: note.displayTitle, segmentID: segment?.id, excerpt: String(text.prefix(160))))
            context.blocks.append("[\(number)] \(label)\n\(text)")
            used += text.count + label.count
        }
        func addSummary(_ note: Note) throws {
            let head = "\(note.displayTitle), \(Clock.shortDate(note.started))"
            if let summary = try store.summaries(noteID: note.id).last { add(note, segment: nil, label: tr("Summary of \(head)", "סיכום של \(head)"), text: summary.plainText) }
            add(note, segment: nil, label: tr("Personal note of \(head)", "הפתק האישי של \(head)"), text: note.personalNote)
            if note.transcriptDeletedAt != nil { context.summaryOnly.append(note.displayTitle) }
        }
        func transcript(_ note: Note, _ segments: [Segment]) {
            for segment in segments { add(note, segment: segment, label: "\(note.displayTitle) \(Clock.offset(segment.start)) \(segment.speakerLabel):", text: segment.text) }
        }

        if all.count == 1, let note = all.first {
            try addSummary(note)
            transcript(note, try store.segments(noteID: note.id))
        } else {
            let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let ranked = try store.notesMatching(question: question, noteIDs: Set(byID.keys), limit: recipe ? 40 : 12).compactMap { byID[$0] }
            let chosen = recipe ? Array(all.prefix(40)) : ranked
            for note in chosen {
                try addSummary(note)
                if recipe, try store.summaries(noteID: note.id).isEmpty { transcript(note, Array(try store.segments(noteID: note.id).prefix(120))) }
            }
            for segment in try store.passages(for: question, noteIDs: Set(byID.keys), limit: 60) { if let note = byID[segment.noteID] { transcript(note, [segment]) } }
        }
        if case .folder(let id) = scope {
            for file in try store.files(folderID: id) { if let owner = all.first { add(owner, segment: nil, label: tr("File in the folder: \(file.name)", "קובץ בתיקייה: \(file.name)"), text: String(file.text.prefix(40_000))) } }
        }
        return context
    }

    public func ask(_ question: String, scope: ChatScope, history: [ChatMessage] = [], recipe: Recipe? = nil, attachments: [ChatAttachment] = [], model: String,
                    progress: @Sendable (String) -> Void = { _ in }) async throws -> ChatAnswer {
        let context = try context(question: recipe?.prompt ?? question, scope: scope, recipe: recipe != nil)
        guard !context.blocks.isEmpty || !attachments.isEmpty else { return ChatAnswer(text: Self.notFound, sources: [], found: false) }
        let system = tr("""
        You answer the user's questions from their meetings. \(PromptText.dataRule)
        Answer in the language of the question, briefly and to the point. After each claim, give the source number in square brackets, for example [3].
        Rely only on the sources and the attached files. If the answer isn't in them, write exactly: \(Self.notFound)
        "\(Channel.me.label)" in the transcript is the user. Don't use tables.
        """, """
        אתה עונה על שאלות של המשתמש לפי הפגישות שלו. \(PromptText.dataRule)
        ענה בעברית, קצר ולעניין. אחרי כל טענה ציין את מספר המקור בסוגריים מרובעים, למשל [3].
        הסתמך רק על המקורות והקבצים שצורפו. אם התשובה לא נמצאת בהם, כתוב בדיוק: \(Self.notFound)
        "\(Channel.me.label)" בתמלול הוא המשתמש עצמו. אל תשתמש בטבלאות.
        """)
        var parts = [PromptText.wrap("sources", context.blocks.joined(separator: "\n\n"))]
        for file in attachments { parts.append(PromptText.wrap("attachment", "\(file.name)\n\(file.text.prefix(80_000))")) }
        if !history.isEmpty { parts.append(PromptText.wrap("history", history.suffix(6).map { tr("\($0.role == .user ? "Question" : "Answer"): \($0.text)", "\($0.role == .user ? "שאלה" : "תשובה"): \($0.text)") }.joined(separator: "\n"))) }
        parts.append(tr("The question: \(recipe.map { $0.prompt + (question.isEmpty || question == $0.name ? "" : "\n\(question)") } ?? question)", "השאלה: \(recipe.map { $0.prompt + (question.isEmpty || question == $0.name ? "" : "\n\(question)") } ?? question)"))

        var text = ""
        for try await piece in engine.stream(LLMRequest(system: system, prompt: parts.joined(separator: "\n\n"), model: model)) { text += piece; progress(text) }
        var answer = Self.resolve(text, sources: context.sources)
        if answer.found, !context.summaryOnly.isEmpty, Set(context.sources.map(\.noteID)).count == context.summaryOnly.count {
            answer.text = tr("\(context.summaryOnly.count == 1 ? "The meeting's transcript was" : "The meetings' transcripts were") deleted, so the answer relies on the summary only.\n\n", "התמלול של \(context.summaryOnly.count == 1 ? "הפגישה" : "הפגישות") נמחק, ולכן התשובה נשענת על הסיכום בלבד.\n\n") + answer.text
        }
        return answer
    }

    /// Keeps only references that were really offered to the model.
    static func resolve(_ text: String, sources: [ChatSource]) -> ChatAnswer {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.trimmingCharacters(in: .punctuationCharacters) == notFound { return ChatAnswer(text: notFound, sources: [], found: false) }
        guard let expression = try? NSRegularExpression(pattern: #"\[(\d+(?:\s*,\s*\d+)*)\]"#) else { return ChatAnswer(text: trimmed, sources: [], found: true) }
        var used: [ChatSource] = [], output = "", cursor = trimmed.startIndex
        for match in expression.matches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) {
            guard let whole = Range(match.range, in: trimmed), let inner = Range(match.range(at: 1), in: trimmed) else { continue }
            let valid = trimmed[inner].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.compactMap { number in sources.first { $0.number == number } }
            output += trimmed[cursor..<whole.lowerBound] + valid.map { "[\($0.number)]" }.joined()
            for source in valid where !used.contains(source) { used.append(source) }
            cursor = whole.upperBound
        }
        return ChatAnswer(text: output + trimmed[cursor...], sources: used, found: true)
    }
}

extension Store {
    public func chats() throws -> [Chat] {
        try db.query("SELECT id,title,scope,updated FROM chat ORDER BY updated DESC", []) { Chat(id: $0.string(0), title: $0.string(1), scope: try Self.decode(ChatScope.self, $0.string(2)), updated: $0.date(3)) }
    }
    public func save(_ chat: Chat) throws {
        try db.run("INSERT INTO chat VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET title=excluded.title,updated=excluded.updated", chat.id, chat.title, try Self.encode(chat.scope), chat.updated)
    }
    public func deleteChat(_ id: String) throws { try db.run("DELETE FROM chat WHERE id=?", id) }
    public func messages(chatID: String) throws -> [ChatMessage] {
        try db.query("SELECT id,chat_id,role,text,sources,recipe_name,created FROM chat_message WHERE chat_id=? ORDER BY created, rowid", chatID) {
            ChatMessage(id: $0.string(0), chatID: $0.string(1), role: ChatMessage.Role(rawValue: $0.string(2)) ?? .assistant, text: $0.string(3),
                        sources: try Self.decode([ChatSource].self, $0.string(4)), recipeName: $0.optString(5), created: $0.date(6))
        }
    }
    public func save(_ message: ChatMessage) throws {
        try db.run("INSERT OR REPLACE INTO chat_message VALUES(?,?,?,?,?,?,?)", message.id, message.chatID, message.role.rawValue, message.text, try Self.encode(message.sources), message.recipeName, message.created)
    }
}
