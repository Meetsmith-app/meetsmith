import AppKit
import Foundation
import Testing
@testable import MeetsmithCore

@Suite struct TransferTests {
    private func sample(_ store: Store) throws -> (Note, Summary) {
        let note = try makeNote(store, "תכנון Q4 עם Acme", event: event("e", at: base), lines: [(.me, "נסגור ב-12.5")], personal: "- לבדוק מחיר")
        let source = try store.segments(noteID: note.id)[0].id
        let value = Summary(noteID: note.id, templateID: "t", templateName: "t", sections: [SummarySection(heading: "לוח זמנים", lines: [
            SummaryLine(text: "Zoom יחליף את Teams ב-1.1.2027.", sources: [source]), SummaryLine(text: "המחיר 4,500 ש״ח, ראו https://acme.com/offer", sources: [source]), SummaryLine(text: "All systems are go", sources: [source])])],
            actions: [ActionItem(action: "לשלוח חוזה", owner: "דנה", detail: "עד יום ג׳", sources: [source])], created: base)
        try store.save(value)
        return (note, value)
    }

    @Test func f23_directionPerParagraph() {
        #expect(HebrewText.direction("שלום Zoom") == .rtl)
        #expect(HebrewText.direction("Zoom יחליף את Teams בינואר") == .rtl)
        #expect(HebrewText.direction("All systems are go") == .ltr)
        #expect(HebrewText.direction("The word שלום means hello and peace") == .ltr)
        #expect(HebrewText.direction("12.5.2027") == .rtl)
        #expect(HebrewText.markedForPaste("Zoom יחליף את Teams").hasPrefix("\u{200F}"))
        #expect(!HebrewText.markedForPaste("All go").hasPrefix("\u{200F}"))
    }

    @Test func f33_wordFileIsRightToLeft() throws {
        let store = try freshStore(), (note, value) = try sample(store)
        let data = WordDocument.make(note: note, summary: value)
        let text = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil)
        #expect(text.string.contains("Zoom יחליף את Teams ב-1.1.2027.") && text.string.contains("לשלוח חוזה (דנה): עד יום ג׳"))
        func writing(_ line: String) -> NSWritingDirection? { (text.attribute(.paragraphStyle, at: (text.string as NSString).range(of: line).location, effectiveRange: nil) as? NSParagraphStyle)?.baseWritingDirection }
        #expect(writing("Zoom יחליף") == .rightToLeft && writing("תכנון Q4") == .rightToLeft && writing("לוח זמנים") == .rightToLeft)
        #expect(writing("All systems") != .rightToLeft)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).docx")
        try data.write(to: file)
        let unzip = Process(); unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); unzip.arguments = ["-tqq", file.path]
        try unzip.run(); unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)
        let xml = WordDocument.paragraph("Zoom יחליף את Teams.", bullet: true)
        #expect(xml.contains("<w:bidi/>") && xml.contains("<w:numPr>") && xml.contains("<w:rPr></w:rPr><w:t xml:space=\"preserve\">Zoom</w:t>") && xml.contains("<w:rtl/></w:rPr><w:t xml:space=\"preserve\">.</w:t>"))
    }

    @Test func f33_copyHTMLAndPlain() throws {
        let store = try freshStore(), (note, value) = try sample(store)
        let html = Exporter.html(note: note, summary: value)
        #expect(html.contains("<li dir=\"rtl\" style=\"text-align:right;direction:rtl\">Zoom יחליף") && html.contains("<li dir=\"ltr\"") && html.contains("<h2 dir=\"rtl\""))
        let plain = Exporter.plainText(note: note, summary: value)
        #expect(plain.contains("\u{200F}• Zoom יחליף") && plain.contains("• לשלוח חוזה (דנה): עד יום ג׳"))
        #expect(Exporter.escape("<b>&\"") == "&lt;b&gt;&amp;&quot;")
    }

    @Test func f33_markdownAndTranscript() throws {
        let store = try freshStore(), (note, value) = try sample(store), text = Exporter.markdown(note: note, summary: value)
        #expect(text.hasPrefix("# תכנון Q4 עם Acme") && text.contains("## לוח זמנים") && text.contains("- [ ] **לשלוח חוזה** (דנה)") && text.contains("- לבדוק מחיר"))
        #expect(Exporter.transcript(try store.segments(noteID: note.id)) == "[00:00] אני: נסגור ב-12.5")
        #expect(Exporter.safeFileName("../a/b:c") == "a b c")
    }

    @Test func f50_csvHasEveryNoteAndBOM() throws {
        let store = try freshStore(); _ = try sample(store)
        try makeNote(store, "=HYPERLINK(1)"); let gone = try makeNote(store, "עם \"מרכאות\""); try store.moveToTrash(gone.id)
        let data = try Exporter.csv(store: store), text = String(decoding: data, as: UTF8.self)
        #expect(Array(data.prefix(3)) == [0xEF, 0xBB, 0xBF])
        #expect(text.components(separatedBy: "\r\n").count - 2 == 3)
        #expect(text.contains("\"'=HYPERLINK(1)\"") && text.contains("\"עם \"\"מרכאות\"\"\"") && text.contains("נסגור ב-12.5"))
    }

    @Test func f20_hebrewSubtitles() throws {
        let srt = "1\r\n00:00:01,500 --> 00:00:03,000\r\nדנה: שלום לכולם\r\n\r\n2\r\n00:00:04,000 --> 00:01:05,250\r\nאני: נתחיל\r\nמהתקציב\r\n"
        let parsed = try TranscriptImporter.parse(srt, title: "ישיבה")
        #expect(parsed.lines == [.init(start: 1.5, end: 3, speaker: "דנה", text: "שלום לכולם"), .init(start: 4, end: 65.25, speaker: "אני", text: "נתחיל מהתקציב")])
        let vtt = try TranscriptImporter.parse("WEBVTT\n\n00:10.000 --> 00:12.000 align:start\n<v רון כהן>יש <i>עדכון</i></v>\n\n00:02.000 --> 00:03.000\nקודם\n", title: "x")
        #expect(vtt.lines.map(\.text) == ["קודם", "יש עדכון"] && vtt.lines[1].speaker == "רון כהן")
        let store = try freshStore(), note = try store.importTranscript(parsed, now: base)
        let saved = try store.segments(noteID: note.id)
        #expect(saved.map(\.speakerLabel) == ["דנה", "אני"] && saved.map(\.start) == [1.5, 4] && saved[1].channel == .me)
        #expect(try store.search("תקציב").count == 1)
    }

    @Test func f20_textMarkdownAndOldEncoding() throws {
        let text = try TranscriptImporter.parse("# סיכום יומי\n\n**דנה**: בוקר טוב\n[00:30] רון: הגעתי\nסתם שורה. עם: נקודתיים\n", title: "x")
        #expect(text.title == "סיכום יומי" && text.lines.map(\.speaker) == ["דנה", "רון", nil] && text.lines[1].start == 30)
        let windows = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsHebrew.rawValue)))
        #expect(try TranscriptImporter.decode(try #require("שלום".data(using: windows)), name: "x") == "שלום")
        #expect(throws: ImportError.self) { try TranscriptImporter.parse("\n\n", title: "x") }
        #expect(throws: ImportError.self) { try TranscriptImporter.read(URL(fileURLWithPath: "/tmp/a.exe")) }
    }
}
