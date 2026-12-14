import AppKit
import MeetsmithCore
import UniformTypeIdentifiers

extension AppModel {
    /// A focused PDF of the meeting, by speaker, from the summary and the full transcript.
    func makeDocument(note: Note, summary: Summary) {
        guard Features.allows(.documents) else { notice = Notice(text: Features.unavailableText, isError: true); return }
        guard !documentsWriting.contains(note.id) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let title = note.title.isEmpty ? tr("Meeting summary", "סיכום פגישה") : note.title
        panel.nameFieldStringValue = "\(title) \(Clock.shortDate(note.started).replacingOccurrences(of: ".", with: "-")).pdf".replacingOccurrences(of: "/", with: "-")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        documentsWriting.insert(note.id)
        DiagnosticLog.shared.write("document start note=\(note.id) skill=\(settings.documentSkill)")
        Task {
            defer { documentsWriting.remove(note.id) }
            do {
                let segments = try store.segments(noteID: note.id)
                let guidance = DocumentSkill.guidance(named: settings.documentSkill)
                let input = DocumentInput(note: note, summary: summary, segments: segments, profile: settings.profile,
                                          language: settings.summaryLanguage.promptName, model: settings.model, skillGuidance: guidance)
                // The whole transcript is read, so the answer can take longer than a summary.
                let started = Date()
                DiagnosticLog.shared.write("document writer start segments=\(segments.count) skillText=\(guidance?.count ?? 0) engine=\(settings.engine.rawValue)")
                let document = try await DocumentWriter(engine: engine(timeout: 600)).write(input)
                DiagnosticLog.shared.write("document writer done in \(Int(Date().timeIntervalSince(started)))s speakers=\(document.speakers.count) sections=\(document.sections.count) tasks=\(document.tasks.count) added=\(document.added.count)")
                let html = DocumentHTML.render(document, date: note.started, participants: participants(note: note, segments: segments))
                DiagnosticLog.shared.write("document html \(html.utf8.count) bytes")
                try await PDFRenderer.write(html: html, to: url)
                DiagnosticLog.shared.write("document saved in \(Int(Date().timeIntervalSince(started)))s")
                NSWorkspace.shared.open(url)
                let added = document.added.count
                notice = Notice(text: added == 0 ? tr("The document is ready", "המסמך מוכן") : tr("The document is ready. \(added) important points from the transcript that the summary missed were added.", "המסמך מוכן. נוספו מהתמלול \(added) נקודות חשובות שלא היו בסיכום."))
            } catch {
                DiagnosticLog.shared.write("document failed: \(error.localizedDescription)")
                notice = Notice(text: tr("The document wasn't created. \(error.localizedDescription)", "המסמך לא נוצר. \(error.localizedDescription)"), isError: true)
            }
        }
    }

    /// Who spoke, and invitees from the calendar who did not.
    private func participants(note: Note, segments: [Segment]) -> [String] {
        var names: [String] = []
        for segment in segments where !names.contains(segment.speakerLabel) && segment.speakerLabel != Channel.others.label && segment.speakerLabel != Channel.me.label { names.append(segment.speakerLabel) }
        for attendee in note.event?.attendees ?? [] where !names.contains(attendee.displayName) { names.append(attendee.displayName) }
        return names
    }
}
