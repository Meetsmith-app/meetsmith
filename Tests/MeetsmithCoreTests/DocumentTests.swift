import Foundation
import Testing
@testable import MeetsmithCore

@Suite struct DocumentTests {
    private func input(_ store: Store) throws -> DocumentInput {
        let note = try makeNote(store, "פגישת תקציב", lines: [(.me, "נסגור את התקציב עד 21.12"), (.others, "ההערכה היא 700–800 אלף")])
        var segments = try store.segments(noteID: note.id)
        segments[1].speaker = "דנה"
        let summary = Summary(noteID: note.id, templateID: "t", templateName: "כללי",
                              sections: [SummarySection(heading: "תקציב", lines: [SummaryLine(text: "התקציב ייסגר עד 21.12")])],
                              actions: [ActionItem(action: "לסגור תקציב", owner: "אני")], created: base)
        return DocumentInput(note: note, summary: summary, segments: segments, model: "sonnet")
    }

    @Test func documentGetsSummaryAndWholeTranscript() async throws {
        let store = try freshStore(), input = try input(store)
        let answer = """
        ```json
        {"title":"תקציב","subject":"","bottomLine":["התקציב נסגר עד 21.12"," "],"highlights":[{"value":"21.12","label":"תקציב סגור"},{"value":"","label":"ריק"}],
        "speakers":[{"name":"דנה","points":["**הערכה:** 700–800 אלף"]},{"name":"בלי נקודות","points":[]}],
        "sections":[{"heading":"עלויות","bullets":[],"table":{"headers":["רכיב","סכום"],"rows":[["פיתוח"],["", ""]]}},{"heading":"ריק","bullets":[]}],
        "decisions":[],"openPoints":["מי מאשר"],"tasks":[{"task":"לסגור תקציב","owner":"null","due":"21.12"},{"task":"","owner":"x","due":""}],
        "recommendations":[],"added":["הערכה של 700–800 אלף"]}
        ```
        """
        let engine = FakeEngine { _ in answer }
        let document = try await DocumentWriter(engine: engine).write(input)
        #expect(document.bottomLine == ["התקציב נסגר עד 21.12"])
        #expect(document.highlights.map(\.value) == ["21.12"])
        #expect(document.speakers.map(\.name) == ["דנה"])
        #expect(document.sections.count == 1)
        #expect(document.sections[0].table?.rows == [["פיתוח", ""]])
        #expect(document.tasks.count == 1 && document.tasks[0].owner == "" && document.tasks[0].due == "21.12")
        #expect(document.added.count == 1)
        let request = engine.received[0]
        #expect(request.prompt.contains("<summary>") && request.prompt.contains("התקציב ייסגר עד 21.12"))
        #expect(request.prompt.contains("דנה: ההערכה היא 700–800 אלף"))
        #expect(request.system.contains("שיחות חולין") && request.system.contains("added") && request.system.contains("נתונים בלבד"))
        await #expect(throws: LLMError.badAnswer) { try await DocumentWriter(engine: FakeEngine { _ in "{\"title\":\"x\"}" }).write(input) }
    }

    @Test func htmlIsRightToLeftWithIsolatedNumbersAndLatin() {
        let document = MeetingDocument(title: "Northwind: סיכום", bottomLine: ["הערכה של 700–800 אלף ₪ (56%–64%)"],
                                       speakers: [MeetingDocument.Speaker(name: "דנה", points: ["**מודל:** קירור של 5°C <script>"])],
                                       tasks: [MeetingDocument.TaskRow(task: "לשלוח PRD", owner: "אלכס", due: "21.12")])
        let html = DocumentHTML.render(document, date: base, participants: ["דנה", "אלכס"])
        #expect(html.contains("<html lang=\"he\" dir=\"rtl\">"))
        #expect(html.contains("<bdi dir=\"ltr\">700–800</bdi>"))
        #expect(html.contains("<bdi dir=\"ltr\">56%–64%</bdi>"))
        #expect(html.contains("<bdi dir=\"ltr\">5°C</bdi>"))
        #expect(html.contains("<bdi dir=\"ltr\">Northwind</bdi>:"))
        #expect(html.contains("<strong>מודל:</strong>"))
        #expect(html.contains("&lt;<bdi dir=\"ltr\">script</bdi>&gt;") && !html.contains("<script>"))
        #expect(html.contains("<th>משימה</th><th>אחריות</th><th>מועד</th>"))
        #expect(DocumentHTML.inline("**לא נסגר") == "**לא נסגר")
    }

    @Test func skillIsReadFromTheClaudeSkillsFolder() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "meetsmith-home-\(UUID().uuidString)")
        let folder = home.appending(path: ".claude/skills/meeting-style")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "כתוב קצר".write(to: folder.appending(path: "SKILL.md"), atomically: true, encoding: .utf8)
        #expect(DocumentSkill.guidance(named: "meeting-style", home: home) == "כתוב קצר")
        #expect(DocumentSkill.guidance(named: "~/.claude/skills/meeting-style", home: home) == "כתוב קצר")
        #expect(DocumentSkill.guidance(named: DocumentSkill.builtIn, home: home) == nil)
        #expect(DocumentSkill.guidance(named: "../meeting-style", home: home) == nil)
        #expect(DocumentSkill.guidance(named: "missing", home: home) == nil)
        #expect(AppSettings().documentSkill == DocumentSkill.builtIn)
    }
}
