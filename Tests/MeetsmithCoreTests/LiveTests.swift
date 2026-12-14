import Foundation
import Testing
@testable import MeetsmithCore

private let live = ProcessInfo.processInfo.environment["MEETSMITH_LIVE"] == "1"

/// Real calls through the user's own Claude Code, on an invented meeting. They run only with MEETSMITH_LIVE=1.
@Suite(.serialized, .enabled(if: live)) struct LiveTests {
    private let lines: [(Channel, String)] = [
        (.others, "בוקר טוב נועם. רצינו לעבור על ההשקה של האתר ועל התקציב"),
        (.me, "בוקר טוב דנה. העיצוב סגור, נשארו תיקונים במסך התשלום"),
        (.others, "אנחנו רוצים לעלות לאוויר ב-12 בינואר. זה אפשרי?"),
        (.me, "כן. אני אשלח לך גרסה לבדיקה עד יום חמישי"),
        (.others, "מעולה. התקציב שאושר הוא 45,000 שקלים לרבעון, כולל תחזוקה"),
        (.me, "מתאים. חסר לי אישור סופי על הטקסטים"),
        (.others, "אני אעביר לך את הטקסטים עד מחר בצהריים"),
    ]
    private func engine() throws -> ClaudeCLIEngine { ClaudeCLIEngine(executable: try #require(ClaudeCLIEngine.locate())) }
    private func meeting(_ store: Store) throws -> (Note, [Segment]) {
        let note = Note(id: "live", title: "", started: base, ended: base.addingTimeInterval(1800), event: event("live", "סטטוס אתר", at: base, guests: [guest("דנה לוי", "dana@client.example")]))
        let segments = lines.enumerated().map { Segment(noteID: note.id, channel: $1.0, speaker: $1.0 == .others ? "דנה לוי" : nil, start: Double($0) * 12, end: Double($0) * 12 + 10, text: $1.1) }
        try store.save(note); try store.add(segments)
        return (note, segments)
    }

    @Test func live_summaryHasSourcesAndNoInventedOwner() async throws {
        let store = try freshStore(), (note, segments) = try meeting(store), template = try #require(Library.templates.first)
        let began = Date()
        let result = try await Summarizer(engine: engine()).summarize(SummaryInput(note: note, segments: segments, template: template, model: AppSettings().model), now: base)
        print(Exporter.markdown(note: note, summary: result.summary)); print("seconds \(Date().timeIntervalSince(began))")
        #expect(!result.title.isEmpty && result.rejectedSources == 0)
        #expect(result.summary.allLines.allSatisfy { !$0.sources.isEmpty })
        #expect(result.summary.plainText.contains("45,000") && result.summary.plainText.contains("12"))
        #expect(result.summary.actions.count == 2 || result.summary.actions.count == 3)
        #expect(Date().timeIntervalSince(began) < 90)
        // The follow-up mail uses this summary, so both are checked with one meeting.
        var profile = Profile(); profile.name = "נועם"
        let draft = try await FollowUpWriter.write(note: note, summary: result.summary, profile: profile, samples: [], engine: engine(), model: AppSettings().model)
        print(draft.subject, draft.body, separator: "\n")
        #expect(draft.recipients == ["dana@client.example"] && draft.body.contains("45,000") && HebrewText.direction(draft.body) == .rtl)
    }

    @Test func live_chatAnswersFromTheMeetingOnly() async throws {
        let store = try freshStore(); _ = try meeting(store)
        let chat = ChatService(store: store, engine: try engine()), model = AppSettings().model
        let answer = try await chat.ask("איזה תקציב אושר?", scope: .note("live"), model: model)
        print(answer.text)
        #expect(answer.text.contains("45,000") && !answer.sources.isEmpty)
        let missing = try await chat.ask("איזה צבע נבחר ללוגו?", scope: .note("live"), model: model)
        print(missing.text)
        #expect(!missing.found)
    }
}
