import Foundation

public enum SummaryPolicy {
    public static let delay: TimeInterval = 10
    public static let minimumDuration: TimeInterval = 180
    /// After the Claude plan's usage limit, the summary is tried again this often, until it is written or the note is opened and retried by hand.
    public static let rateLimitRetry: TimeInterval = 15 * 60
    public static var rateLimitedText: String { tr("You've reached your AI usage limit. Meetsmith will try writing the summary again on its own in 15 minutes.", "הגעת למגבלת השימוש ב-Claude. Meetsmith ינסה לכתוב את הסיכום שוב בעצמו בעוד 15 דקות.") }

    public static func shouldSummarize(segments: [Segment], duration: TimeInterval, existing: Int) -> Bool { !segments.isEmpty && duration >= minimumDuration && existing == 0 }
    /// Four chapters for a short meeting, growing to eight for an hour or more.
    public static func sectionLimit(duration: TimeInterval) -> Int { min(8, max(4, 4 + Int(duration / 900))) }
}

public struct SummaryResult: Sendable { public var title: String; public var summary: Summary; public var rejectedSources: Int }

public struct SummaryInput: Sendable {
    public var note: Note
    public var segments: [Segment]
    public var template: Template
    public var vocabulary: [String]
    public var profile: Profile
    public var language: String
    public var model: String
    public init(note: Note, segments: [Segment], template: Template, vocabulary: [String] = [], profile: Profile = Profile(), language: String = SummaryLanguage.english.promptName, model: String) {
        self.note = note; self.segments = segments; self.template = template; self.vocabulary = vocabulary
        self.profile = profile; self.language = language; self.model = model
    }
    var duration: TimeInterval { (segments.map(\.end).max() ?? 0) - (segments.map(\.start).min() ?? 0) }
}

public struct Summarizer: Sendable {
    /// About 240k characters is close to four hours of Hebrew speech; longer meetings are written in parts.
    static let charactersPerCall = 240_000
    private let engine: any LLMEngine
    public init(engine: any LLMEngine) { self.engine = engine }

    public func summarize(_ input: SummaryInput, now: Date, progress: @Sendable (String) -> Void = { _ in }) async throws -> SummaryResult {
        guard !input.segments.isEmpty else { throw LLMError.failed(tr("No transcript to summarize", "אין תמלול לסכם")) }
        var result: SummaryResult?
        for part in Self.parts(input.segments) {
            let next = try await write(input, range: part, now: now, progress: progress)
            if result == nil { result = next } else {
                result?.summary.sections += next.summary.sections
                result?.summary.actions += next.summary.actions
                result?.rejectedSources += next.rejectedSources
            }
        }
        guard let result else { throw LLMError.badAnswer }
        return result
    }

    static func parts(_ segments: [Segment]) -> [Range<Int>] {
        var parts: [Range<Int>] = [], start = 0, size = 0
        for (index, segment) in segments.enumerated() {
            if size + segment.text.count > charactersPerCall, index > start { parts.append(start..<index); start = index; size = 0 }
            size += segment.text.count + 24
        }
        parts.append(start..<segments.count)
        return parts
    }

    private func write(_ input: SummaryInput, range: Range<Int>, now: Date, progress: @Sendable (String) -> Void) async throws -> SummaryResult {
        let request = LLMRequest(system: Self.system(input), prompt: Self.prompt(input, range: range), model: input.model, maxTokens: 16_000)
        var answer = "", reported = 0
        for try await piece in engine.stream(request) {
            answer += piece
            if answer.count - reported > 60 { reported = answer.count; progress(answer) }
        }
        return try Self.parse(answer, input: input, range: range, now: now)
    }

    // MARK: Prompt

    static func system(_ input: SummaryInput) -> String {
        let sections = input.template.sections.isEmpty
            ? tr("Choose sections by the topics that came up, at most \(SummaryPolicy.sectionLimit(duration: input.duration)).", "בחר פרקים לפי הנושאים שעלו, לכל היותר \(SummaryPolicy.sectionLimit(duration: input.duration)).")
            : tr("Use these sections, in this order, and skip a section that has no content:\n", "השתמש בפרקים האלה, בסדר הזה, ודלג על פרק שאין לו תוכן:\n") + input.template.sections.map { "- \($0.heading): \($0.guidance)" }.joined(separator: "\n")
        return tr("""
        You write accurate meeting summaries in \(input.language). \(PromptText.dataRule)
        Meeting type: \(input.template.name). \(input.template.context)
        \(sections)
        Rules:
        - Write only what was said. Don't fill in details, names, dates or numbers that weren't said.
        - Only what matters: decisions, commitments, numbers, amounts, dates, requirements, risks and questions left open.
        - Leave out small talk, greetings, jokes, technical trouble on the call (audio, screen sharing, connection), tangents and repetition. Don't write lines like "The participants introduced themselves".
        - When it matters who said something, use the speaker's name as it appears in the transcript.
        - The transcript is automatic and may contain mistakes. If something is unclear, don't guess.
        - Each line is one short sentence. Every line must list the transcript segment numbers that support it.
        - The user's personal note shows what matters to them. Give those topics priority. A line based only on the note gets the source "note".
        - A task is only something someone took on or was asked to do. owner is a name said in the transcript, or "\(Channel.me.label)" for the speaker "\(Channel.me.label)". If nobody was named, write null.
        Return exactly one JSON object, with no text before or after it:
        {"title":"Short title","sections":[{"heading":"...","lines":[{"text":"...","sources":[1,2]}]}],"actions":[{"action":"...","owner":"... or null","detail":"Short explanation","sources":[3]}]}
        """, """
        אתה כותב סיכומי פגישות מדויקים ב\(input.language). \(PromptText.dataRule)
        סוג הפגישה: \(input.template.name). \(input.template.context)
        \(sections)
        כללים:
        - כתוב רק מה שנאמר. אל תשלים פרטים, שמות, תאריכים או מספרים שלא נאמרו.
        - רק מה שחשוב: החלטות, התחייבויות, מספרים, סכומים, מועדים, דרישות, סיכונים ושאלות שנשארו פתוחות.
        - השמט שיחות חולין, ברכות, בדיחות, בעיות טכניות בשיחה (שמיעה, שיתוף מסך, חיבור), סטיות מהנושא וחזרות. אל תכתוב שורות כמו "המשתתפים הציגו את עצמם".
        - כשחשוב מי אמר, כתוב את שם הדובר כפי שהוא מופיע בתמלול.
        - התמלול אוטומטי ועלולות להיות בו טעויות. אם משהו לא ברור, אל תנחש.
        - כל שורה היא משפט קצר אחד. לכל שורה חייבים להיות מספרי קטעים מהתמלול שתומכים בה.
        - הפתק האישי של המשתמש מראה מה חשוב לו. תן לנושאים האלה עדיפות. שורה שנשענת רק עליו תקבל את המקור "note".
        - משימה היא רק דבר שמישהו קיבל על עצמו או התבקש לעשות. owner הוא שם שנאמר בתמלול, או "\(Channel.me.label)" לדובר "\(Channel.me.label)". אם לא נאמר מי, כתוב null.
        החזר אובייקט JSON אחד בלבד, בלי טקסט לפניו או אחריו:
        {"title":"כותרת קצרה","sections":[{"heading":"...","lines":[{"text":"...","sources":[1,2]}]}],"actions":[{"action":"...","owner":"... או null","detail":"הסבר קצר","sources":[3]}]}
        """)
    }

    static func prompt(_ input: SummaryInput, range: Range<Int>) -> String {
        var facts = [tr("Date: \(Clock.longDate(input.note.started))", "תאריך: \(Clock.longDate(input.note.started))")]
        if let event = input.note.event {
            facts.append(tr("Meeting title: \(event.title)", "שם הפגישה: \(event.title)"))
            if !event.attendees.isEmpty { facts.append(tr("Invited: ", "מוזמנים: ") + event.attendees.map(\.displayName).joined(separator: ", ")) }
        }
        let profile = input.profile
        if !profile.name.isEmpty { facts.append(tr("The speaker \"Me\" is \(profile.name)", "הדובר \"אני\" הוא \(profile.name)") + (profile.role.isEmpty ? "" : ", \(profile.role)")) }
        if !profile.company.isEmpty { facts.append(tr("The user's company: \(profile.company). \(profile.companyDescription)", "החברה של המשתמש: \(profile.company). \(profile.companyDescription)")) }
        if !input.vocabulary.isEmpty { facts.append(tr("Correct spelling of names and terms: ", "איות נכון של שמות ומונחים: ") + input.vocabulary.prefix(150).joined(separator: ", ")) }
        let lines = range.map { "[\($0 + 1)] \(Clock.offset(input.segments[$0].start)) \(input.segments[$0].speakerLabel): \(input.segments[$0].text)" }
        return [PromptText.wrap("details", facts.joined(separator: "\n")),
                input.note.personalNote.isEmpty ? "" : PromptText.wrap("personal_note", input.note.personalNote),
                PromptText.wrap("transcript", lines.joined(separator: "\n"))].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    // MARK: Validation

    private struct Answer: Decodable {
        struct Line: Decodable { var text: String; var sources: [SourceRef]? }
        struct Section: Decodable { var heading: String; var lines: [Line]? }
        struct Action: Decodable { var action: String; var owner: String?; var detail: String?; var sources: [SourceRef]? }
        var title: String?
        var sections: [Section]
        var actions: [Action]?
    }
    private enum SourceRef: Decodable {
        case segment(Int), note, invalid
        init(from decoder: any Decoder) throws {
            let box = try decoder.singleValueContainer()
            if let number = try? box.decode(Int.self) { self = .segment(number); return }
            let text = (try? box.decode(String.self)) ?? ""
            self = text == "note" ? .note : Int(text.filter(\.isNumber)).map(SourceRef.segment) ?? .invalid
        }
    }

    static func parse(_ answer: String, input: SummaryInput, range: Range<Int>, now: Date) throws -> SummaryResult {
        guard let data = LooseJSON.slice(in: answer), let decoded = try? JSONDecoder().decode(Answer.self, from: data) else { throw LLMError.badAnswer }
        var rejected = 0
        /// nil means the line has no support at all and must not be shown.
        func resolve(_ refs: [SourceRef]?) -> [String]? {
            var ids: [String] = [], fromNote = false
            for ref in refs ?? [] {
                switch ref {
                case .segment(let number) where range.contains(number - 1): if !ids.contains(input.segments[number - 1].id) { ids.append(input.segments[number - 1].id) }
                case .note where !input.note.personalNote.isEmpty: fromNote = true
                default: rejected += 1
                }
            }
            return ids.isEmpty && !fromNote ? nil : ids
        }
        let sections = decoded.sections.compactMap { section -> SummarySection? in
            let lines = (section.lines ?? []).compactMap { line -> SummaryLine? in
                let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, let sources = resolve(line.sources) else { return nil }
                return SummaryLine(text: text, sources: sources)
            }
            return lines.isEmpty ? nil : SummarySection(heading: section.heading, lines: lines)
        }
        let actions = (decoded.actions ?? []).compactMap { item -> ActionItem? in
            guard !item.action.isEmpty, let sources = resolve(item.sources) else { return nil }
            return ActionItem(action: item.action, owner: validOwner(item.owner, segments: input.segments), detail: item.detail ?? "", sources: sources)
        }
        guard !sections.isEmpty || !actions.isEmpty else { throw LLMError.badAnswer }
        let summary = Summary(noteID: input.note.id, templateID: input.template.id, templateName: input.template.name, sections: sections, actions: actions, created: now)
        return SummaryResult(title: decoded.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", summary: summary, rejectedSources: rejected)
    }

    /// An owner must be "me", a known speaker, or a name somebody said.
    static func validOwner(_ owner: String?, segments: [Segment]) -> String? {
        guard let owner = owner?.trimmingCharacters(in: .whitespacesAndNewlines), !owner.isEmpty, owner.lowercased() != "null" else { return nil }
        if owner == Channel.me.label { return segments.contains { $0.channel == .me } ? owner : nil }
        if segments.contains(where: { $0.speaker == owner }) { return owner }
        let said = Set(segments.flatMap { HebrewText.tokens($0.text) })
        let names = HebrewText.tokens(owner).filter { $0.count >= 2 }
        return names.contains { name in said.contains(name) || HebrewText.prefixes.contains { said.contains($0 + name) } } ? owner : nil
    }

    /// Finished lines of a half-written answer, for showing progress.
    public static func preview(_ partial: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: #""(?:heading|text|action)"\s*:\s*"((?:[^"\\]|\\.)*)""#) else { return [] }
        return expression.matches(in: partial, range: NSRange(partial.startIndex..., in: partial)).compactMap { match in
            Range(match.range(at: 1), in: partial).map { partial[$0].replacingOccurrences(of: "\\\"", with: "\"") }
        }
    }
}

public enum Clock {
    /// 1:02:03 or 02:03 from the start of the note.
    public static func offset(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) : String(format: "%02d:%02d", total / 60, total % 60)
    }
    private static func format(_ date: Date, _ template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.dateFormat = template
        return formatter.string(from: date)
    }
    public static func longDate(_ date: Date) -> String { format(date, tr("EEEE, MMMM d, yyyy", "EEEE, d בMMMM yyyy")) }
    public static func shortDate(_ date: Date) -> String { format(date, "d.M.yyyy") }
    public static func time(_ date: Date) -> String { format(date, "HH:mm") }
}
