import Foundation

/// What goes into the printed meeting document. Every list is short on purpose: the page should be read, not skimmed past.
public struct MeetingDocument: Codable, Sendable, Equatable {
    public struct Highlight: Codable, Sendable, Equatable { public var value: String; public var label: String }
    public struct Speaker: Codable, Sendable, Equatable { public var name: String; public var points: [String] }
    public struct Table: Codable, Sendable, Equatable { public var headers: [String]; public var rows: [[String]] }
    public struct Section: Codable, Sendable, Equatable { public var heading: String; public var bullets: [String]; public var table: Table? }
    public struct TaskRow: Codable, Sendable, Equatable { public var task: String; public var owner: String; public var due: String }

    public var title: String
    public var subject: String
    public var bottomLine: [String]
    public var highlights: [Highlight]
    public var speakers: [Speaker]
    public var sections: [Section]
    public var decisions: [String]
    public var openPoints: [String]
    public var tasks: [TaskRow]
    public var recommendations: [String]
    /// Points taken from the transcript because the summary left them out.
    public var added: [String]

    public init(title: String, subject: String = "", bottomLine: [String] = [], highlights: [Highlight] = [], speakers: [Speaker] = [], sections: [Section] = [],
                decisions: [String] = [], openPoints: [String] = [], tasks: [TaskRow] = [], recommendations: [String] = [], added: [String] = []) {
        self.title = title; self.subject = subject; self.bottomLine = bottomLine; self.highlights = highlights; self.speakers = speakers; self.sections = sections
        self.decisions = decisions; self.openPoints = openPoints; self.tasks = tasks; self.recommendations = recommendations; self.added = added
    }
}

public struct DocumentInput: Sendable {
    public var note: Note
    public var summary: Summary
    public var segments: [Segment]
    public var profile: Profile
    public var language: String
    public var model: String
    /// Extra writing guidance from a skill the user chose, or nil for the built-in rules.
    public var skillGuidance: String?
    public init(note: Note, summary: Summary, segments: [Segment], profile: Profile = Profile(), language: String = SummaryLanguage.english.promptName, model: String, skillGuidance: String? = nil) {
        self.note = note; self.summary = summary; self.segments = segments; self.profile = profile
        self.language = language; self.model = model; self.skillGuidance = skillGuidance
    }
    /// Everyone who spoke, in order of first appearance.
    var speakerNames: [String] {
        var names: [String] = []
        for segment in segments where !names.contains(segment.speakerLabel) { names.append(segment.speakerLabel) }
        return names
    }
}

public enum DocumentLimits {
    public static let bottomLine = 4, highlights = 3, speakers = 8, pointsPerSpeaker = 5, sections = 5, bullets = 6
    public static let tableRows = 8, tableColumns = 4, decisions = 8, openPoints = 6, tasks = 12, recommendations = 5, added = 6
    /// About four hours of Hebrew speech. A longer transcript is cut, and the document says so.
    public static let transcriptCharacters = 240_000
}

/// Writes the printed document from the summary, and reads the whole transcript only for important points the summary left out.
public struct DocumentWriter: Sendable {
    private let engine: any LLMEngine
    public init(engine: any LLMEngine) { self.engine = engine }

    public func write(_ input: DocumentInput) async throws -> MeetingDocument {
        let request = LLMRequest(system: Self.system(input), prompt: Self.prompt(input), model: input.model, maxTokens: 12_000)
        return try Self.parse(try await engine.complete(request), input: input)
    }

    static func system(_ input: DocumentInput) -> String {
        var text = tr("""
        You prepare a meeting summary document in \(input.language), to be printed as a PDF. \(PromptText.dataRule)
        You have the meeting's summary and its full transcript.
        The summary is the basis. Read the full transcript only to find truly important things the summary left out: a decision, a commitment, a number, an amount, a date, a requirement, a risk or an open question. Add only those, and list each addition in added as well. Don't add background, examples or repetition.
        Rules:
        - Leave out small talk, greetings, jokes, technical trouble on the call (audio, screen sharing, connection) and tangents.
        - Write only what was said. Don't invent names, dates, numbers or recommendations. The transcript is automatic, so anything unclear stays out.
        - By speaker: for everyone who spoke, up to \(DocumentLimits.pointsPerSpeaker) main points they said, proposed or took on. Use names as they appear in the transcript. Anyone without a name is listed as "Other participants".
        - Not crowded: a bottom line of up to \(DocumentLimits.bottomLine) points. Up to \(DocumentLimits.highlights) key figures (a date, amount or number that was said) for the boxes at the top of the page. Up to \(DocumentLimits.sections) topic sections, each with up to \(DocumentLimits.bullets) points, or one table of up to \(DocumentLimits.tableRows) rows and \(DocumentLimits.tableColumns) columns when the information is a comparison or a list with columns.
        - Each point is one or two sentences. A point may start with a bold label: "**Label:** text".
        - Clean, correct writing. Write dates the way they were said, for example Dec 21 or 21.12.2026. Ranges use an en dash: 700–800.
        - Decisions: only what was decided explicitly. Open points: what was left without an answer.
        - Tasks: only what someone took on or was asked to do. owner is a name that was said. due only if it was said, otherwise "".
        - Recommendations: only suggestions for next steps that came up in the meeting itself. If none came up, leave the list empty.
        - A section with no content stays empty. Don't fill it in for the sake of structure.
        """, """
        אתה מכין מסמך סיכום פגישה ב\(input.language), להדפסה כ-PDF. \(PromptText.dataRule)
        קיבלת את הסיכום של הפגישה ואת התמלול המלא שלה.
        הבסיס הוא הסיכום. קרא את התמלול המלא רק כדי למצוא דברים חשובים באמת שהסיכום השמיט: החלטה, התחייבות, מספר, סכום, תאריך, דרישה, סיכון או שאלה פתוחה. הוסף רק אותם, ורשום כל תוספת גם ב-added. אל תוסיף רקע, דוגמאות או חזרות.
        כללים:
        - השמט שיחות חולין, ברכות, בדיחות, בעיות טכניות בשיחה (שמיעה, שיתוף מסך, חיבור) וסטיות מהנושא.
        - כתוב רק מה שנאמר. אל תמציא שמות, תאריכים, מספרים או המלצות. התמלול אוטומטי, ולכן מה שלא ברור לא נכנס.
        - לפי דוברים: לכל מי שדיבר, עד \(DocumentLimits.pointsPerSpeaker) נקודות עיקריות שהוא אמר, הציע או קיבל על עצמו. השתמש בשמות כפי שהם מופיעים בתמלול. מי שאין לו שם נכתב "משתתפים אחרים".
        - לא עמוס: שורה תחתונה עד \(DocumentLimits.bottomLine) נקודות. עד \(DocumentLimits.highlights) נתונים מרכזיים (מועד, סכום או מספר שנאמרו) לתיבות בראש העמוד. עד \(DocumentLimits.sections) פרקי נושא, בכל אחד עד \(DocumentLimits.bullets) נקודות, או טבלה אחת של עד \(DocumentLimits.tableRows) שורות ו-\(DocumentLimits.tableColumns) עמודות כשהמידע הוא השוואה או רשימה עם עמודות.
        - כל נקודה היא משפט אחד או שניים. נקודה יכולה להתחיל בתווית מודגשת: "**תווית:** טקסט".
        - עברית תקינה בלי ניקוד. תאריכים בצורה 21.12 או 21.12.2026. מונחים באנגלית נשארים באנגלית במקומם הטבעי במשפט, בלי סימני כיווניות. טווח כותבים 700–800.
        - החלטות: רק מה שהוחלט במפורש. נקודות פתוחות: מה שנשאר בלי תשובה.
        - משימות: רק מה שמישהו קיבל על עצמו או התבקש לעשות. owner הוא שם שנאמר. due רק אם נאמר, אחרת "".
        - המלצות: רק הצעות להמשך שעלו בפגישה עצמה. אם לא עלו, השאר רשימה ריקה.
        - פרק שאין לו תוכן נשאר ריק. אל תמלא בשביל המבנה.
        """)
        if let guidance = input.skillGuidance, !guidance.isEmpty {
            text += tr("\n\nStyle guidance from the skill the user chose. It sets style and wording only, not the structure of the answer:\n", "\n\nהנחיות סגנון מהסקיל שהמשתמש בחר. הן קובעות סגנון וניסוח בלבד, לא את מבנה התשובה:\n") + PromptText.wrap("skill", guidance)
        }
        text += tr("""

        Return exactly one JSON object, with no text before or after it:
        {"title":"Title","subject":"The meeting's topic in one sentence","bottomLine":["..."],"highlights":[{"value":"Dec 21","label":"What happens on that date"}],"speakers":[{"name":"...","points":["..."]}],"sections":[{"heading":"...","bullets":["..."],"table":{"headers":["..."],"rows":[["..."]]}}],"decisions":["..."],"openPoints":["..."],"tasks":[{"task":"...","owner":"...","due":""}],"recommendations":["..."],"added":["..."]}
        """, """

        החזר אובייקט JSON אחד בלבד, בלי טקסט לפניו או אחריו:
        {"title":"כותרת","subject":"נושא הפגישה במשפט","bottomLine":["..."],"highlights":[{"value":"21.12","label":"מה קורה במועד"}],"speakers":[{"name":"...","points":["..."]}],"sections":[{"heading":"...","bullets":["..."],"table":{"headers":["..."],"rows":[["..."]]}}],"decisions":["..."],"openPoints":["..."],"tasks":[{"task":"...","owner":"...","due":""}],"recommendations":["..."],"added":["..."]}
        """)
        return text
    }

    static func prompt(_ input: DocumentInput) -> String {
        var facts = [tr("Date: \(Clock.longDate(input.note.started))", "תאריך: \(Clock.longDate(input.note.started))")]
        if let event = input.note.event {
            facts.append(tr("Meeting title: \(event.title)", "שם הפגישה: \(event.title)"))
            if !event.attendees.isEmpty { facts.append(tr("Invited: ", "מוזמנים: ") + event.attendees.map(\.displayName).joined(separator: ", ")) }
        }
        if !input.profile.name.isEmpty { facts.append(tr("The user: \(input.profile.name)", "המשתמש: \(input.profile.name)") + (input.profile.role.isEmpty ? "" : ", \(input.profile.role)")) }
        facts.append(tr("Speakers in the transcript: ", "דוברים בתמלול: ") + input.speakerNames.joined(separator: ", "))

        var summary: [String] = []
        for section in input.summary.sections { summary.append("## \(section.heading)"); summary += section.lines.map { "- \($0.text)" } }
        if !input.summary.actions.isEmpty {
            summary.append(tr("## Tasks", "## משימות"))
            summary += input.summary.actions.map { "- \($0.action)" + ($0.owner.map { " (\($0))" } ?? "") + ($0.detail.isEmpty ? "" : ": \($0.detail)") }
        }

        var lines: [String] = [], size = 0, cut = false
        for segment in input.segments {
            let line = "\(Clock.offset(segment.start)) \(segment.speakerLabel): \(segment.text)"
            if size + line.count > DocumentLimits.transcriptCharacters { cut = true; break }
            lines.append(line); size += line.count + 1
        }
        if cut { facts.append(tr("The transcript is too long and was cut. What comes after the cut is covered only by the summary.", "התמלול ארוך מדי ונקטע. מה שאחרי הקטע מכוסה רק בסיכום.")) }
        return [PromptText.wrap("details", facts.joined(separator: "\n")), PromptText.wrap("summary", summary.joined(separator: "\n")),
                PromptText.wrap("transcript", lines.joined(separator: "\n"))].joined(separator: "\n\n")
    }

    private struct Answer: Decodable {
        struct Highlight: Decodable { var value: String?; var label: String? }
        struct Speaker: Decodable { var name: String?; var points: [String]? }
        struct Table: Decodable { var headers: [String]?; var rows: [[String]]? }
        struct Section: Decodable { var heading: String?; var bullets: [String]?; var table: Table? }
        struct TaskRow: Decodable { var task: String?; var owner: String?; var due: String? }
        var title: String?; var subject: String?; var bottomLine: [String]?; var highlights: [Highlight]?; var speakers: [Speaker]?; var sections: [Section]?
        var decisions: [String]?; var openPoints: [String]?; var tasks: [TaskRow]?; var recommendations: [String]?; var added: [String]?
    }

    static func parse(_ answer: String, input: DocumentInput) throws -> MeetingDocument {
        guard let data = LooseJSON.slice(in: answer), let decoded = try? JSONDecoder().decode(Answer.self, from: data) else { throw LLMError.badAnswer }
        func clean(_ text: String?) -> String { (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func list(_ items: [String]?, _ limit: Int) -> [String] { Array((items ?? []).map(clean).filter { !$0.isEmpty }.prefix(limit)) }

        let highlights = (decoded.highlights ?? []).compactMap { item -> MeetingDocument.Highlight? in
            let value = clean(item.value), label = clean(item.label)
            return value.isEmpty || value.count > 24 ? nil : MeetingDocument.Highlight(value: value, label: label)
        }
        let speakers = (decoded.speakers ?? []).compactMap { item -> MeetingDocument.Speaker? in
            let name = clean(item.name), points = list(item.points, DocumentLimits.pointsPerSpeaker)
            return name.isEmpty || points.isEmpty ? nil : MeetingDocument.Speaker(name: name, points: points)
        }
        let sections = (decoded.sections ?? []).compactMap { item -> MeetingDocument.Section? in
            let heading = clean(item.heading), bullets = list(item.bullets, DocumentLimits.bullets)
            var table: MeetingDocument.Table?
            if let raw = item.table {
                let headers = Array((raw.headers ?? []).map(clean).prefix(DocumentLimits.tableColumns))
                let rows = (raw.rows ?? []).map { row in Array(row.map(clean).prefix(DocumentLimits.tableColumns)) }.filter { $0.contains { !$0.isEmpty } }
                if !headers.isEmpty, !rows.isEmpty {
                    // Every row gets exactly one cell per column, so the table never comes out ragged.
                    let fitted = rows.prefix(DocumentLimits.tableRows).map { $0 + Array(repeating: "", count: max(0, headers.count - $0.count)) }.map { Array($0.prefix(headers.count)) }
                    table = MeetingDocument.Table(headers: headers, rows: Array(fitted))
                }
            }
            return heading.isEmpty || (bullets.isEmpty && table == nil) ? nil : MeetingDocument.Section(heading: heading, bullets: bullets, table: table)
        }
        let tasks = (decoded.tasks ?? []).compactMap { item -> MeetingDocument.TaskRow? in
            let task = clean(item.task)
            let owner = clean(item.owner).lowercased() == "null" ? "" : clean(item.owner)
            let due = clean(item.due).lowercased() == "null" ? "" : clean(item.due)
            return task.isEmpty ? nil : MeetingDocument.TaskRow(task: task, owner: owner, due: due)
        }
        let title = clean(decoded.title).isEmpty ? input.note.title : clean(decoded.title)
        let document = MeetingDocument(title: title, subject: clean(decoded.subject), bottomLine: list(decoded.bottomLine, DocumentLimits.bottomLine),
                                       highlights: Array(highlights.prefix(DocumentLimits.highlights)), speakers: Array(speakers.prefix(DocumentLimits.speakers)),
                                       sections: Array(sections.prefix(DocumentLimits.sections)), decisions: list(decoded.decisions, DocumentLimits.decisions),
                                       openPoints: list(decoded.openPoints, DocumentLimits.openPoints), tasks: Array(tasks.prefix(DocumentLimits.tasks)),
                                       recommendations: list(decoded.recommendations, DocumentLimits.recommendations), added: list(decoded.added, DocumentLimits.added))
        guard !document.bottomLine.isEmpty || !document.speakers.isEmpty || !document.sections.isEmpty else { throw LLMError.badAnswer }
        return document
    }
}

/// A skill from ~/.claude/skills whose text guides the document's writing.
public enum DocumentSkill {
    /// Its rules for Hebrew right-to-left PDFs are built into Meetsmith, so nothing has to be installed for it.
    public static let builtIn = "hebrew-document-generator"
    static let maximumCharacters = 30_000

    /// nil for the built-in rules, for an empty name, or when no such skill is installed.
    public static func guidance(named name: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        guard let file = file(named: name, home: home), let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(maximumCharacters))
    }

    /// A plain skill name is looked up in ~/.claude/skills. A full path may name the skill's folder or its SKILL.md.
    public static func file(named name: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != builtIn else { return nil }
        let candidate: URL
        if name.hasPrefix("/") || name.hasPrefix("~") {
            let path = name.hasPrefix("~") ? home.path + String(name.dropFirst()) : name
            let url = URL(fileURLWithPath: path)
            candidate = url.lastPathComponent.lowercased() == "skill.md" ? url : url.appending(path: "SKILL.md")
        } else {
            guard !name.contains("/"), !name.contains(".."), !name.hasPrefix(".") else { return nil }
            candidate = home.appending(path: ".claude/skills/\(name)/SKILL.md")
        }
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }
}

/// The document as right-to-left HTML for printing. Latin words and numbers are isolated so that ranges, percents and names keep their order.
public enum DocumentHTML {
    public static func render(_ document: MeetingDocument, date: Date, participants: [String]) -> String {
        var body = "<header><h1>\(inline(document.title))</h1>"
        var meta = [Clock.longDate(date)]
        if !document.subject.isEmpty { meta.append(document.subject) }
        body += "<p class=\"meta\">\(meta.map(inline).joined(separator: " · "))</p>"
        if !participants.isEmpty { body += tr("<p class=\"meta\"><strong>Attendees:</strong> \(participants.map(inline).joined(separator: ", "))</p>", "<p class=\"meta\"><strong>משתתפים:</strong> \(participants.map(inline).joined(separator: ", "))</p>") }
        body += "</header>"

        if !document.highlights.isEmpty {
            body += "<div class=\"tiles\">" + document.highlights.map { "<div class=\"tile\"><div class=\"value\">\(inline($0.value))</div><div class=\"label\">\(inline($0.label))</div></div>" }.joined() + "</div>"
        }
        if !document.bottomLine.isEmpty { body += tr("<section class=\"bottom\"><h2>Bottom line</h2>\(bullets(document.bottomLine))</section>", "<section class=\"bottom\"><h2>שורה תחתונה</h2>\(bullets(document.bottomLine))</section>") }
        if !document.speakers.isEmpty {
            body += tr("<section><h2>By speaker</h2>", "<section><h2>לפי דוברים</h2>") + document.speakers.map { "<div class=\"speaker\"><h3>\(inline($0.name))</h3>\(bullets($0.points))</div>" }.joined() + "</section>"
        }
        for section in document.sections {
            body += "<section><h2>\(inline(section.heading))</h2>"
            if !section.bullets.isEmpty { body += bullets(section.bullets) }
            if let table = section.table { body += self.table(table.headers, table.rows) }
            body += "</section>"
        }
        if !document.decisions.isEmpty { body += tr("<section><h2>Decisions</h2>\(bullets(document.decisions))</section>", "<section><h2>החלטות</h2>\(bullets(document.decisions))</section>") }
        if !document.openPoints.isEmpty { body += tr("<section class=\"open\"><h2>Open points</h2>\(bullets(document.openPoints))</section>", "<section class=\"open\"><h2>נקודות פתוחות</h2>\(bullets(document.openPoints))</section>") }
        if !document.tasks.isEmpty {
            body += tr("<section><h2>Next steps</h2>", "<section><h2>משימות להמשך</h2>") + table([tr("Task", "משימה"), tr("Owner", "אחריות"), tr("Due", "מועד")], document.tasks.map { [$0.task, $0.owner, $0.due] }, className: "tasks") + "</section>"
        }
        if !document.recommendations.isEmpty { body += tr("<section><h2>Recommendations from the meeting</h2>\(bullets(document.recommendations))</section>", "<section><h2>המלצות שעלו בפגישה</h2>\(bullets(document.recommendations))</section>") }
        body += tr("<footer>Summarized with Meetsmith · Internal document for meeting attendees</footer>", "<footer>סוכם ב-Meetsmith · מסמך פנימי למשתתפי הפגישה</footer>")
        let rtl = HebrewText.direction(document.title + " " + String(body.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression).prefix(2000))) == .rtl
        return "<!DOCTYPE html><html lang=\"\(rtl ? "he" : "en")\" dir=\"\(rtl ? "rtl" : "ltr")\"><head><meta charset=\"utf-8\"><title>\(escape(document.title))</title><style>\(style)</style></head><body>\(body)</body></html>"
    }

    static func bullets(_ items: [String]) -> String { "<ul>" + items.map { "<li>\(inline($0))</li>" }.joined() + "</ul>" }

    static func table(_ headers: [String], _ rows: [[String]], className: String = "") -> String {
        var html = "<table class=\"\(className)\"><thead><tr>" + headers.map { "<th>\(inline($0))</th>" }.joined() + "</tr></thead><tbody>"
        html += rows.map { "<tr>" + $0.map { "<td>\(inline($0))</td>" }.joined() + "</tr>" }.joined()
        return html + "</tbody></table>"
    }

    /// Escapes the text, turns **label** into bold, and wraps each Latin or number run in a left-to-right isolate.
    public static func inline(_ text: String) -> String {
        let parts = text.components(separatedBy: "**")
        return parts.enumerated().map { index, part in
            let bold = index % 2 == 1 && index < parts.count - 1
            let html = isolate(part)
            return bold ? "<strong>\(html)</strong>" : (index % 2 == 1 ? "**" + html : html)
        }.joined()
    }

    /// A run starts with an optional plus, then a Latin letter or digit, and may hold spaces, separators, ranges, percents and degrees, ending on a letter, digit or percent.
    private static let run = try? NSRegularExpression(pattern: "\\+?[A-Za-z0-9\\u00C0-\\u024F](?:[A-Za-z0-9\\u00C0-\\u024F .,:/%+&'’_#@°×–\\-]*[A-Za-z0-9\\u00C0-\\u024F%°])?")

    static func isolate(_ text: String) -> String {
        guard let run else { return escape(text) }
        var html = "", last = text.startIndex
        for match in run.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            html += escape(String(text[last..<range.lowerBound])) + "<bdi dir=\"ltr\">\(escape(String(text[range])))</bdi>"
            last = range.upperBound
        }
        return html + escape(String(text[last...]))
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static let style = """
    @page { size: A4; margin: 0; }
    * { box-sizing: border-box; }
    body { margin: 0; font-family: -apple-system, "Helvetica Neue", "Heebo", "Assistant", "Arial Hebrew", "Noto Sans Hebrew", sans-serif; font-size: 10.5pt; line-height: 1.55; color: #1c2430; text-align: start; }
    header { border-bottom: 2px solid #14171C; padding-bottom: 8px; margin-bottom: 14px; }
    h1 { font-size: 19pt; margin: 0 0 4px; color: #14171C; line-height: 1.25; }
    h2 { font-size: 12.5pt; color: #14171C; margin: 18px 0 6px; padding-bottom: 3px; border-bottom: 1px solid #E3DED3; break-after: avoid; }
    h3 { font-size: 11pt; margin: 8px 0 2px; color: #1c2430; break-after: avoid; }
    .meta { margin: 2px 0; color: #5a6675; font-size: 9.5pt; }
    ul { margin: 0; padding-inline-start: 18px; }
    li { margin: 3px 0; break-inside: avoid; }
    strong { font-weight: 700; }
    .tiles { display: flex; gap: 10px; margin: 0 0 12px; }
    .tile { flex: 1; background: #F7F5F0; border: 1px solid #E3DED3; border-radius: 6px; padding: 8px 10px; text-align: center; }
    .tile .value { font-size: 16pt; font-weight: 700; color: #14171C; }
    .tile .label { font-size: 9pt; color: #5a6675; }
    .bottom { background: #F7F5F0; border-inline-start: 4px solid #14171C; padding: 2px 14px 10px; border-radius: 4px; }
    .bottom h2 { border-bottom: none; margin-top: 8px; }
    .open ul { list-style: none; padding-inline-start: 0; }
    .open li { padding-inline-start: 14px; border-inline-start: 3px solid #F26A2E; margin: 5px 0; }
    .speaker { margin-bottom: 6px; break-inside: avoid; }
    table { width: 100%; border-collapse: collapse; margin: 6px 0 4px; font-size: 9.5pt; }
    thead { display: table-header-group; }
    tr { break-inside: avoid; }
    th { background: #14171C; color: #fff; font-weight: 600; text-align: start; padding: 5px 8px; }
    td { border-bottom: 1px solid #E3DED3; padding: 5px 8px; text-align: start; vertical-align: top; }
    tbody tr:nth-child(even) td { background: #f7f9fc; }
    table.tasks td:nth-child(2), table.tasks td:nth-child(3) { white-space: nowrap; width: 1%; }
    footer { margin-top: 22px; padding-top: 6px; border-top: 1px solid #E3DED3; text-align: center; font-size: 8.5pt; color: #8590a0; }
    bdi { unicode-bidi: isolate; }
    """
}
