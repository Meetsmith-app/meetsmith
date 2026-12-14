import Foundation

public enum Exporter {
    static func actionLine(_ item: ActionItem) -> String { item.action + (item.owner.map { " (\($0))" } ?? "") }

    public static func markdown(note: Note, summary: Summary?) -> String {
        var lines = ["# \(note.displayTitle)", "", details(note), ""]
        for section in summary?.sections ?? [] { lines += ["## \(section.heading)", ""] + section.lines.map { "- \($0.text)" } + [""] }
        if let actions = summary?.actions, !actions.isEmpty {
            lines += [tr("## Tasks", "## משימות"), ""]
            for item in actions { lines.append("- [ ] **\(item.action)**" + (item.owner.map { " (\($0))" } ?? "")); if !item.detail.isEmpty { lines.append("  \(item.detail)") } }
            lines.append("")
        }
        if !note.personalNote.isEmpty { lines += [tr("## My note", "## הפתק שלי"), "", note.personalNote, ""] }
        return lines.joined(separator: "\n")
    }

    static func details(_ note: Note) -> String {
        let guests = (note.event?.others ?? []).map(\.displayName).joined(separator: ", ")
        return "\(Clock.longDate(note.started)), \(Clock.time(note.started))" + (guests.isEmpty ? "" : " · \(guests)")
    }

    /// Plain text keeps its direction in WhatsApp and Mail through right-to-left marks.
    public static func plainText(note: Note, summary: Summary?) -> String {
        var lines = [note.displayTitle, details(note), ""]
        for section in summary?.sections ?? [] { lines += [section.heading] + section.lines.map { "• \($0.text)" } + [""] }
        if let actions = summary?.actions, !actions.isEmpty { lines += [tr("Tasks", "משימות")] + actions.map { "• " + actionLine($0) + ($0.detail.isEmpty ? "" : ": \($0.detail)") } + [""] }
        if summary == nil, !note.personalNote.isEmpty { lines.append(note.personalNote) }
        return lines.map(HebrewText.markedForPaste).joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    public static func transcript(_ segments: [Segment]) -> String { segments.map { "[\(Clock.offset($0.start))] \($0.speakerLabel): \($0.text)" }.joined(separator: "\n") }

    /// Rich clipboard content. Every block carries its own direction, which Word and Mail keep.
    public static func html(note: Note, summary: Summary?) -> String {
        func block(_ tag: String, _ text: String, bold: String? = nil) -> String {
            let direction = HebrewText.direction((bold ?? "") + text) == .rtl ? "rtl" : "ltr"
            let side = direction == "rtl" ? "right" : "left"
            return "<\(tag) dir=\"\(direction)\" style=\"text-align:\(side);direction:\(direction)\">\(bold.map { "<b>\(escape($0))</b>" } ?? "")\(escape(text))</\(tag)>"
        }
        let listDirection = HebrewText.direction(note.displayTitle + " " + (summary?.sections.first?.lines.first?.text ?? note.personalNote)) == .rtl ? "rtl" : "ltr"
        var body = block("h1", note.displayTitle) + block("p", details(note))
        for section in summary?.sections ?? [] { body += block("h2", section.heading) + "<ul dir=\"\(listDirection)\">" + section.lines.map { block("li", $0.text) }.joined() + "</ul>" }
        if let actions = summary?.actions, !actions.isEmpty {
            body += block("h2", tr("Tasks", "משימות")) + "<ul dir=\"\(listDirection)\">" + actions.map { block("li", ($0.owner.map { " (\($0))" } ?? "") + ($0.detail.isEmpty ? "" : ": \($0.detail)"), bold: $0.action) }.joined() + "</ul>"
        }
        if summary == nil { body += note.personalNote.split(separator: "\n").map { block("p", String($0)) }.joined() }
        return "<html dir=\"\(listDirection)\" lang=\"\(listDirection == "rtl" ? "he" : "en")\"><head><meta charset=\"utf-8\"></head><body dir=\"\(listDirection)\" style=\"font-family:Arial,sans-serif\">\(body)</body></html>"
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: CSV of everything

    public static var csvHeader: [String] { [tr("ID", "מזהה"), tr("Title", "כותרת"), tr("Start", "התחלה"), tr("End", "סיום"), tr("Attendees", "משתתפים"), tr("Folders", "תיקיות"), tr("Summary", "סיכום"), tr("Tasks", "משימות"), tr("Personal note", "פתק אישי"), tr("Transcript", "תמלול"), tr("In Trash", "באשפה")] }

    /// Starts with a byte order mark so that Excel reads the Hebrew correctly.
    public static func csv(store: Store) throws -> Data {
        let folders = Dictionary(try store.folders().map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var text = "\u{FEFF}" + csvHeader.map(cell).joined(separator: ",") + "\r\n"
        for note in try store.notes(includeTrash: true) {
            let summary = try store.summaries(noteID: note.id).last
            let row = [note.id, note.displayTitle, stamp(note.started), note.ended.map(stamp) ?? "", (note.event?.others ?? []).map(\.displayName).joined(separator: "; "),
                       try store.folders(ofNote: note.id).compactMap { folders[$0] }.joined(separator: "; "),
                       (summary?.sections ?? []).map { "\($0.heading): \($0.lines.map(\.text).joined(separator: " "))" }.joined(separator: "\n"),
                       (summary?.actions ?? []).map(actionLine).joined(separator: "\n"), note.personalNote, transcript(try store.segments(noteID: note.id)), note.deletedAt == nil ? "" : tr("Yes", "כן")]
            text += row.map(cell).joined(separator: ",") + "\r\n"
        }
        return Data(text.utf8)
    }

    private static func stamp(_ date: Date) -> String { "\(Clock.shortDate(date)) \(Clock.time(date))" }

    /// A cell that starts like a formula would run in a spreadsheet, so it is made plain text.
    static func cell(_ value: String) -> String {
        let safe = value.first.map { "=+-@\t".contains($0) } == true ? "'" + value : value
        return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: File names

    public static func safeFileName(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return cleaned.isEmpty ? tr("Meeting", "פגישה") : String(cleaned.prefix(80))
    }
    public static func fileDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
