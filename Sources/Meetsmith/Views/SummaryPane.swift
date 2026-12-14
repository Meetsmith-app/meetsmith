import MeetsmithCore
import SwiftUI

struct SummaryPane: View {
    @Environment(AppModel.self) private var model
    /// Text of the user's own note; thoughts typed above the summary go to its end.
    @Binding var own: String
    @State private var thought = ""
    let note: Note
    let summaries: [Summary]
    let shown: Summary?
    let hasTranscript: Bool
    @Binding var summaryID: String?
    @State private var editing: Summary?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !summaries.isEmpty || hasTranscript { tools }
                if shown != nil || model.summaryStates[note.id] != nil {
                    TextField(tr("Add a thought to my note", "להוסיף מחשבה לפתק שלי"), text: $thought, axis: .vertical).textFieldStyle(.plain).font(Theme.body).onSubmit { let text = thought.trimmingCharacters(in: .whitespacesAndNewlines); if !text.isEmpty { own += (own.isEmpty ? "" : "\n") + text }; thought = "" }
                }
                switch model.summaryStates[note.id] {
                case .waiting: Strip(symbol: "hourglass", text: tr("The summary will be written in a few seconds. If recording resumes, it will wait.", "הסיכום ייכתב בעוד כמה שניות. אם התיעוד יתחדש, הוא יחכה."))
                case .writing(let lines): WritingView(lines: lines)
                case .failed(let reason): StateMessage(symbol: "exclamationmark.triangle", title: tr("The summary wasn't written", "הסיכום לא נכתב"), text: reason, tint: Theme.record, button: tr("Try again", "ניסיון נוסף")) { again(model.settings.defaultTemplateID) }
                case nil: EmptyView()
                }
                if model.documentsWriting.contains(note.id) { Strip(symbol: "doc.richtext", text: tr("Making a PDF from the summary and the full transcript. This takes up to a few minutes, and it opens when it's ready.", "מכין מסמך PDF מהסיכום ומהתמלול המלא. זה לוקח עד כמה דקות, והוא ייפתח כשיהיה מוכן.")) }
                if let shown { if let draft = editing, draft.id == shown.id { editor } else { reading(shown) } } else if model.summaryStates[note.id] == nil { empty }
            }.padding(.horizontal, 24).padding(.vertical, 12).frame(maxWidth: 800, alignment: .leading).frame(maxWidth: .infinity)
        }
    }

    private var tools: some View {
        HStack(spacing: 8) {
            ForEach(summaries) { item in
                Button(item.templateName) { summaryID = item.id }.buttonStyle(.plain).font(.system(size: 13, weight: item.id == shown?.id ? .semibold : .regular)).foregroundStyle(item.id == shown?.id ? Theme.accent : Theme.muted)
                    .padding(.horizontal, 10).frame(height: 28).background(item.id == shown?.id ? Theme.raised : .clear, in: .capsule)
                    .contextMenu { Button(tr("Delete this summary", "מחיקת הסיכום הזה")) { model.change { try model.store.deleteSummary(item) } } }
            }
            Menu(shown == nil ? tr("Write summary", "כתיבת סיכום") : tr("Another template", "תבנית אחרת")) { ForEach(model.templates) { template in Button(template.name) { again(template.id) } } }.menuStyle(.borderlessButton).fixedSize().disabled(!hasTranscript)
                .help(hasTranscript ? "" : tr("The transcript was deleted, so the summary can't be rewritten", "התמלול נמחק, ולכן אי אפשר לכתוב את הסיכום מחדש"))
            Spacer()
            if let shown {
                if editing != nil {
                    Button(tr("Cancel", "ביטול")) { editing = nil }.buttonStyle(QuietButton())
                    Button(tr("Save", "שמירה")) { save() }.buttonStyle(FilledButton())
                } else {
                    IconButton(symbol: "pencil", label: tr("Edit summary", "עריכת הסיכום")) { editing = shown }
                    IconButton(symbol: "doc.on.doc", label: tr("Copy summary", "העתקת הסיכום")) { model.copySummary(note, shown) }
                    if model.documentsWriting.contains(note.id) { ProgressView().controlSize(.small).help(tr("Making the PDF", "מכין מסמך PDF")) }
                    else { IconButton(symbol: "doc.richtext", label: tr("PDF by speaker", "מסמך PDF לפי דוברים")) { model.makeDocument(note: note, summary: shown) }.disabled(!hasTranscript) }
                }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if model.recording?.noteID == note.id { StateMessage(symbol: "text.badge.checkmark", title: tr("The summary will be written when the meeting ends", "הסיכום ייכתב בסוף הפגישה"), text: tr("Meanwhile, you can write in your note or ask about what's been said.", "בינתיים אפשר לכתוב בפתק שלך או לשאול על מה שכבר נאמר.")) }
        else if note.transcriptDeletedAt != nil { StateMessage(symbol: "doc.text.magnifyingglass", title: tr("No summary", "אין סיכום"), text: tr("The transcript was deleted before a summary was written, so it can't be written now.", "התמלול נמחק לפני שנכתב סיכום, ולכן אי אפשר לכתוב אותו עכשיו.")) }
        else if hasTranscript { StateMessage(symbol: "text.alignright", title: tr("No summary yet", "עוד אין סיכום"), text: tr("Meetings shorter than three minutes aren't summarized on their own.", "פגישות קצרות משלוש דקות לא מסוכמות לבד."), button: tr("Write summary", "כתיבת סיכום")) { again(model.settings.defaultTemplateID) } }
        else { StateMessage(symbol: "waveform", title: tr("Nothing to summarize yet", "אין עדיין מה לסכם"), text: tr("Start recording, or write your own note.", "התחל תיעוד, או כתוב פתק משלך."), button: tr("Record", "תיעוד")) { Task { await model.startRecording(note: note) } } }
    }

    private func reading(_ summary: Summary) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(summary.sections) { section in
                VStack(alignment: .leading, spacing: 7) {
                    BidiText(section.heading, font: Theme.heading).accessibilityAddTraits(.isHeader)
                    ForEach(section.lines) { line in SourcedLine(summaryID: summary.id, lineID: line.id, text: line.text, hasSources: !line.sources.isEmpty) }
                }
            }
            if !summary.actions.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text(tr("Tasks", "משימות")).font(Theme.heading).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                    ForEach(summary.actions) { action in
                        HStack(alignment: .top, spacing: 8) {
                            TaskBox(lineID: action.id, noteID: note.id)
                            SourcedLine(summaryID: summary.id, lineID: action.id, text: [action.action, action.owner.map { "(\($0))" } ?? "", action.detail].filter { !$0.isEmpty }.joined(separator: " "), hasSources: !action.sources.isEmpty, bullet: false)
                        }
                    }
                }
            }
            if summary.edited { Text(tr("You edited this summary", "ערכת את הסיכום הזה")).font(Theme.small).foregroundStyle(Theme.muted) }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let draft = Binding($editing) {
                ForEach(draft.sections) { $section in
                    VStack(alignment: .leading, spacing: 6) {
                        TextField(tr("Heading", "כותרת"), text: $section.heading).textFieldStyle(.plain).font(Theme.heading)
                        ForEach($section.lines) { $line in TextField(tr("Line", "שורה"), text: $line.text, axis: .vertical).field() }
                        Button(tr("Add line", "הוספת שורה")) { section.lines.append(SummaryLine(text: "")) }.buttonStyle(QuietButton())
                    }
                }
                if !draft.wrappedValue.actions.isEmpty { Text(tr("Tasks", "משימות")).font(Theme.heading) }
                ForEach(draft.actions) { $action in HStack { TextField(tr("Task", "משימה"), text: $action.action, axis: .vertical).field(); TextField(tr("Owner", "אחראי"), text: Binding(get: { action.owner ?? "" }, set: { action.owner = $0.isEmpty ? nil : $0 })).field().frame(width: 130) } }
            }
        }
    }

    private func save() {
        guard var draft = editing else { return }
        for index in draft.sections.indices { draft.sections[index].lines.removeAll { $0.text.trimmingCharacters(in: .whitespaces).isEmpty } }
        draft.sections.removeAll { $0.lines.isEmpty }
        draft.actions.removeAll { $0.action.trimmingCharacters(in: .whitespaces).isEmpty }
        draft.edited = true
        model.change { try model.store.save(draft) }
        model.syncMarkdown(note.id)
        editing = nil
    }
    private func again(_ templateID: String) { summaryID = nil; Task { await model.summarize(noteID: note.id, templateID: templateID) } }
}

struct WritingView: View {
    let lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(tr("Writing the summary", "כותב סיכום")).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.muted) }
            ForEach(Array(lines.enumerated()), id: \.offset) { BidiText($0.element) }
        }
    }
}

struct TaskBox: View {
    @Environment(AppModel.self) private var model
    let lineID: String, noteID: String
    var body: some View {
        if let task = model.tasks.first(where: { $0.lineID == lineID && $0.noteID == noteID }) {
            Button { var changed = task; changed.done.toggle(); model.change { try model.store.save(changed) } } label: { Image(systemName: task.done ? "checkmark.square.fill" : "square").font(.system(size: 16)).foregroundStyle(task.done ? Theme.good : Theme.muted).frame(width: 22, height: 22) }
                .buttonStyle(.plain).accessibilityLabel(task.done ? tr("Done", "בוצע") : tr("To do", "לביצוע"))
        } else { Image(systemName: "circle.fill").font(.system(size: 5)).foregroundStyle(Theme.muted).frame(width: 22, height: 22) }
    }
}

/// A summary line and, on request, the moments in the transcript it rests on.
struct SourcedLine: View {
    @Environment(AppModel.self) private var model
    let summaryID: String, lineID: String, text: String, hasSources: Bool
    var bullet = true
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if bullet { Circle().fill(Theme.muted).frame(width: 4, height: 4).offset(y: -4).accessibilityHidden(true) }
                BidiText(text)
                if hasSources { Button { open.toggle() } label: { Image(systemName: "quote.opening").font(.system(size: 11)).foregroundStyle(open ? Theme.onAccent : Theme.accent).frame(width: 24, height: 20).background(open ? Theme.accent : Theme.raised, in: .capsule) }.buttonStyle(.plain).help(tr("What was said in the meeting", "מה נאמר בפגישה")).accessibilityLabel(tr("Show the source in the transcript", "הצגת המקור בתמלול")) }
            }
            if open {
                let sources = (try? model.store.sources(summaryID: summaryID, lineID: lineID)) ?? []
                VStack(alignment: .leading, spacing: 8) {
                    if sources.isEmpty { Text(tr("The transcript was deleted, so the source isn't available anymore.", "התמלול נמחק, ולכן המקור כבר לא זמין.")).font(.system(size: 13)).foregroundStyle(Theme.muted) }
                    ForEach(sources) { source in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(source.speakerLabel), \(Clock.offset(source.start))").font(Theme.small).foregroundStyle(source.channel == .me ? Theme.mine : Theme.accent)
                            BidiText(source.text, font: .system(size: 13))
                        }
                    }
                }.padding(12).background(Theme.raised, in: .rect(cornerRadius: 8)).padding(.leading, 12)
            }
        }
    }
}
