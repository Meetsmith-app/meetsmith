import MeetsmithCore
import SwiftUI
import UniformTypeIdentifiers

struct NoteView: View {
    enum Tab: String, CaseIterable {
        case summary, own, transcript, ask
        var label: String { switch self { case .summary: tr("Summary", "סיכום"); case .own: tr("My note", "הפתק שלי"); case .transcript: tr("Transcript", "תמלול"); case .ask: tr("Questions", "שאלות") } }
    }
    @Environment(AppModel.self) private var model
    let note: Note
    @State var tab = Tab.summary
    @State private var title = ""
    @State private var own = ""
    @State private var query = ""
    @State private var followUp: FollowUpDraft?
    @State private var summaryID: String?
    @State private var keepSaving: Task<Void, Never>?

    private var live: LiveRecording? { model.recording?.noteID == note.id ? model.recording : nil }
    private var summaries: [Summary] { _ = model.revision; return (try? model.store.summaries(noteID: note.id)) ?? [] }
    private var shown: Summary? { let all = summaries; return all.first { $0.id == summaryID } ?? all.last }
    private var suggestion: Folder? { _ = model.revision; return try? model.store.suggestedFolder(noteID: note.id) }
    private var segments: [Segment] { _ = model.revision; return (try? model.store.segments(noteID: note.id)) ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            if let live { LiveBar(live: live) }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    if !model.history.isEmpty { IconButton(symbol: "chevron.right", label: tr("Back", "חזרה")) { model.back() } }
                    TextField(tr("Meeting title", "כותרת הפגישה"), text: $title).textFieldStyle(.plain).font(Theme.title).foregroundStyle(Theme.ink).onSubmit(saveTitle).onChange(of: title) { saveSoon() }.accessibilityLabel(tr("Meeting title", "כותרת הפגישה"))
                    if live == nil { Button { Task { await model.startRecording(note: note) } } label: { Label(note.ended == nil || segments.isEmpty ? tr("Record", "תיעוד") : tr("Keep recording", "המשך תיעוד"), systemImage: "record.circle") }.buttonStyle(QuietButton()) }
                    moreMenu
                }
                Text(details.rtl).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(2)
                Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 10)
            if note.recovered { Strip(symbol: "arrow.uturn.backward.circle", text: tr("The recording was interrupted. Everything said until then was transcribed and saved.", "התיעוד נקטע באמצע. מה שנאמר עד הקטיעה תומלל ונשמר."), tint: Theme.mine).padding(.horizontal, 24).padding(.bottom, 8) }
            if live == nil, note.ended != nil, let folder = suggestion { FolderSuggestion(note: note, folder: folder).padding(.horizontal, 24).padding(.bottom, 8) }
            Group {
                switch tab {
                case .summary: SummaryPane(own: $own, note: note, summaries: summaries, shown: shown, hasTranscript: !segments.isEmpty, summaryID: $summaryID)
                case .own: ownNote
                case .transcript: TranscriptPane(note: note, segments: segments, live: live, query: $query)
                case .ask: ChatPane()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if live != nil, let event = note.event { LiveBrief(event: event) }
        }
        .background(Theme.canvas)
        .onAppear { title = note.title; own = note.personalNote; if live != nil { tab = .own }; if model.chatScope != .note(note.id) { model.openChat(scope: .note(note.id)) } }
        .onChange(of: own) { saveSoon() }
        .onChange(of: note.title) { _, new in if new != title { title = new } }
        .onChange(of: model.recording?.noteID) { old, new in if new == note.id { tab = .own } else if old == note.id { tab = .summary } }
        .onDisappear { keepSaving?.cancel(); saveNow() }
        .sheet(item: $followUp) { FollowUpSheet(draft: $0).localized() }
    }

    private var details: String {
        let people = (note.event?.others ?? []).map(\.displayName).joined(separator: ", ")
        let end = note.ended.map { $0.timeIntervalSince(note.started) >= 60 ? "–\(Clock.time($0))" : "" } ?? ""
        return ["\(Clock.longDate(note.started)), \(Clock.time(note.started))\(end)", people, note.event?.calendarName ?? ""].filter { !$0.isEmpty }.joined(separator: " \u{200F}· ")
    }

    private var ownNote: some View {
        VStack(alignment: .leading, spacing: 4) {
            EditorTools().padding(.horizontal, 20)
            MarkdownEditor(text: $own, placeholder: tr("Write what matters to you here. The summary will give it weight.", "כתוב כאן מה שחשוב לך. הסיכום ייתן לזה משקל.")).padding(.horizontal, 20)
            NoteExtras(note: note).padding(.horizontal, 24).padding(.bottom, 12)
        }
    }

    private var moreMenu: some View {
        Menu {
            Button(tr("Copy summary", "העתקת הסיכום")) { model.copySummary(note, shown) }
            Button(tr("Copy transcript", "העתקת התמלול")) { model.copyText(Exporter.transcript(segments), message: tr("Transcript copied", "התמלול הועתק")) }.disabled(segments.isEmpty)
            Button(tr("Follow-up email", "מייל המשך")) { guard let shown else { return }; Task { followUp = await model.followUp(note: note, summary: shown) } }.disabled(shown == nil)
            Divider()
            let name = Exporter.safeFileName(note.displayTitle)
            ShareLink(tr("Share summary", "שיתוף הסיכום"), item: Exporter.plainText(note: note, summary: shown))
            Button(tr("Save as Word", "שמירה כ-Word")) { model.save(WordDocument.make(note: note, summary: shown), name: name + ".docx") }
            Button(tr("Save as Markdown", "שמירה כ-Markdown")) { model.save(Data(Exporter.markdown(note: note, summary: shown).utf8), name: name + ".md") }
            Divider()
            FolderMenu(note: note)
            Button(note.keepForever ? tr("Stop keeping the transcript forever", "ביטול שמירת התמלול לתמיד") : tr("Keep the transcript forever", "שמירת התמלול לתמיד")) { var changed = note; changed.keepForever.toggle(); model.update(changed) }
            Button(tr("Delete only the transcript", "מחיקת התמלול בלבד")) { model.deleteTranscript(note) }.disabled(segments.isEmpty || live != nil)
            Button(tr("Move to Trash", "העברה לאשפה"), role: .destructive) { model.moveToTrash(note) }.disabled(live != nil)
        } label: { Image(systemName: "ellipsis").frame(width: 30, height: 30).contentShape(.rect) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("More actions", "פעולות נוספות"))
    }

    // Typing is saved half a second after the last key.
    private func saveSoon() { keepSaving?.cancel(); keepSaving = Task { try? await Task.sleep(for: .milliseconds(500)); if !Task.isCancelled { saveNow() } } }
    private func saveTitle() { keepSaving?.cancel(); saveNow() }
    private func saveNow() {
        guard var fresh = try? model.store.note(note.id), fresh.title != title || fresh.personalNote != own else { return }
        if fresh.title != title { fresh.title = title; fresh.titleIsAutomatic = title.isEmpty }
        fresh.personalNote = own
        model.update(fresh)
    }
}

extension FollowUpDraft: Identifiable { public var id: String { subject + recipients.joined() } }

/// Offered once after a meeting, until the note is filed or the bar is closed.
struct FolderSuggestion: View {
    @Environment(AppModel.self) private var model
    let note: Note, folder: Folder
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: folder.symbol).foregroundStyle(Theme.accent).accessibilityHidden(true)
            Text(tr("Save in the folder \(folder.name)?", "לשמור בתיקייה \(folder.name)?")).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Menu(tr("Another folder", "תיקייה אחרת")) { ForEach(model.folders.filter { $0.id != folder.id }) { other in Button(other.name) { add(other) } } }.menuStyle(.borderlessButton).fixedSize()
            Button(tr("Add", "הוספה")) { add(folder) }.buttonStyle(FilledButton())
            IconButton(symbol: "xmark", label: tr("No folder", "בלי תיקייה")) { model.change { try model.store.dismissFolderSuggestion(noteID: note.id) } }
        }.padding(.horizontal, 14).padding(.vertical, 7).background(Theme.raised, in: .rect(cornerRadius: 8))
    }
    private func add(_ folder: Folder) { model.change { try model.store.addNote(note.id, toFolder: folder.id) } }
}

struct LiveBar: View {
    @Environment(AppModel.self) private var model
    let live: LiveRecording
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Circle().fill(Theme.record).frame(width: 9, height: 9).accessibilityHidden(true)
                Text(status).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                TimelineView(.periodic(from: live.began, by: 1)) { Text(Clock.offset(max(0, $0.date.timeIntervalSince(live.began)))).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.muted) }
                Spacer()
                VStack(spacing: 1) { LevelMeter(level: live.level[.me] ?? 0, tint: Theme.mine, height: 12); Text(tr("Me", "אני")).font(.system(size: 10)).foregroundStyle(Theme.muted) }
                VStack(spacing: 1) { LevelMeter(level: live.level[.others] ?? 0, height: 12); Text(tr("Others", "האחרים")).font(.system(size: 10)).foregroundStyle(Theme.muted) }
                Button(live.offRecord ? tr("Back to recording", "חזרה לתיעוד") : tr("Off the record", "לא לתיעוד")) { model.setOffRecord(!live.offRecord) }.buttonStyle(QuietButton())
                Button { Task { await model.stopRecording() } } label: { Label(tr("Stop", "עצירה"), systemImage: "stop.fill") }.buttonStyle(FilledButton(tint: Theme.record, text: Theme.onRecord)).disabled(live.state == .finishing)
            }
            if live.showConsent {
                Strip(symbol: "hand.raised", text: tr("Let the attendees know the meeting is being recorded.", "ספר למשתתפים שהפגישה מתועדת."), button: tr("Copy message", "העתקת הודעה")) { model.copyText(model.settings.consentMessage, message: tr("Message copied. You can paste it in the meeting chat.", "ההודעה הועתקה. אפשר להדביק אותה בצ׳אט של הפגישה.")); model.recording?.showConsent = false }
            }
            if live.offRecord { Strip(symbol: "eye.slash", text: tr("What's said now isn't saved or transcribed.", "מה שנאמר עכשיו לא נשמר ולא מתומלל."), tint: Theme.mine) }
            if live.silenceWarning { Strip(symbol: "speaker.slash", text: tr("No speech for a while. Recording will stop soon.", "כבר זמן מה לא נשמע דיבור. התיעוד ייעצר בקרוב."), tint: Theme.mine, button: tr("Keep recording", "להמשיך לתעד")) { model.keepRecording() } }
            ForEach(Channel.allCases, id: \.self) { channel in if let text = live.problem[channel], !text.isEmpty { Strip(symbol: "exclamationmark.triangle", text: "\(channel.label): \(text)", tint: Theme.record) } }
            if !live.heardAnything, live.problem.values.allSatisfy(\.isEmpty) {
                TimelineView(.periodic(from: live.began, by: 5)) { if $0.date.timeIntervalSince(live.began) > 15 { Strip(symbol: "speaker.slash", text: tr("No audio yet. Check that the right microphone is selected and that recording is allowed.", "עוד לא נקלט קול. בדוק שהמיקרופון הנכון נבחר ושיש הרשאת הקלטה."), tint: Theme.mine, button: tr("Permissions", "הרשאות")) { SystemSettings.open(.microphone) } } }
            }
        }.padding(.horizontal, 20).padding(.vertical, 10).background(Theme.surface).overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
    }
    private var status: String { switch live.state { case .finishing: tr("Finishing the transcript", "משלים תמלול"); case .starting: tr("Starting", "מתחיל"); default: live.offRecord ? tr("Paused", "מושהה") : tr("Recording", "מתעד") } }
}

/// Brief at the bottom of a live note; opens and closes, and can be put away.
struct LiveBrief: View {
    @Environment(AppModel.self) private var model
    let event: CalendarEvent
    @State private var open = false
    @State private var hidden = false
    var body: some View {
        if !hidden, !event.others.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Button { open.toggle() } label: { Label(tr("Meeting brief", "תדריך לפגישה"), systemImage: open ? "chevron.down" : "chevron.up").font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(Theme.ink)
                    IconButton(symbol: "xmark", label: tr("Close brief", "סגירת התדריך")) { hidden = true }
                }.frame(height: 38)
                if open { ScrollView { BriefCard(event: event) }.frame(maxHeight: 240).padding(.bottom, 12) }
            }.padding(.horizontal, 20).background(Theme.surface).overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                .task { if model.briefs[event.id] == nil { await model.makeBrief(event) } }
        }
    }
}

struct BriefCard: View {
    @Environment(AppModel.self) private var model
    let event: CalendarEvent
    private var brief: Brief? { model.briefs[event.id] }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch brief?.state {
            case nil, .waiting: ProgressView().controlSize(.small)
            case .noHistory: Text(tr("No meetings with these people have been recorded yet.", "עוד לא תועדו פגישות עם האנשים האלה.")).font(Theme.body).foregroundStyle(Theme.muted)
            case .writing, .ready, .failed:
                if brief?.state == .writing, brief?.text.isEmpty == true { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(tr("Reading earlier meetings", "קורא פגישות קודמות")).font(.system(size: 13)).foregroundStyle(Theme.muted) } }
                if brief?.state == .failed { Text(tr("The brief wasn't written. \(brief?.error ?? "")", "התדריך לא נכתב. \(brief?.error ?? "")")).font(.system(size: 13)).foregroundStyle(Theme.record) }
                if let text = brief?.text, !text.isEmpty { AnswerText(text: text, sources: brief?.sources ?? []) }
                if let items = brief?.openItems, !items.isEmpty {
                    Text(tr("Still open", "נשאר פתוח")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                    ForEach(items) { item in
                        Button { model.screen = .note(item.noteID) } label: { VStack(alignment: .leading, spacing: 1) { BidiText(item.text, font: .system(size: 13)); Text("\(item.noteTitle), \(Clock.shortDate(item.date))").font(Theme.small).foregroundStyle(Theme.accent) } }.buttonStyle(.plain)
                    }
                }
                HStack { ForEach(event.others.prefix(4), id: \.email) { person in Button(person.displayName) { model.screen = .person(person.email) }.buttonStyle(QuietButton()) } }
                if brief?.state != .writing {
                    HStack(spacing: 2) {
                        IconButton(symbol: "hand.thumbsup", label: tr("The brief helped", "התדריך עזר")) { model.rateBrief(event.id, good: true) }
                        IconButton(symbol: "hand.thumbsdown", label: tr("The brief didn't help", "התדריך לא עזר")) { model.rateBrief(event.id, good: false) }
                        IconButton(symbol: "arrow.clockwise", label: tr("Rewrite the brief", "כתיבת התדריך מחדש")) { Task { await model.makeBrief(event) } }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct NoteExtras: View {
    @Environment(AppModel.self) private var model
    let note: Note
    @State private var opened: Store.NoteImage?
    var body: some View {
        let _ = model.revision
        let images = (try? model.store.images(noteID: note.id)) ?? [], links = (try? model.store.links(noteID: note.id)) ?? []
        VStack(alignment: .leading, spacing: 8) {
            if !links.isEmpty { VStack(alignment: .leading, spacing: 3) { ForEach(links.prefix(6), id: \.self) { link in if let url = URL(string: link) { Link(link, destination: url).font(Theme.small).lineLimit(1).environment(\.layoutDirection, .leftToRight) } } } }
            if !images.isEmpty {
                ScrollView(.horizontal) {
                    HStack { ForEach(images) { item in if let picture = NSImage(contentsOf: model.store.imagesFolder.appending(path: item.file)) { Button { opened = item } label: { Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit).frame(height: 84).clipShape(.rect(cornerRadius: 6)) }.buttonStyle(.plain).accessibilityLabel(tr("Picture from the meeting, \(Clock.time(item.at))", "תמונה מהפגישה, \(Clock.time(item.at))")) } } }
                }
            }
        }.sheet(item: $opened) { item in
            VStack { if let picture = NSImage(contentsOf: model.store.imagesFolder.appending(path: item.file)) { Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit) }; Button(tr("Close", "סגירה")) { opened = nil }.keyboardShortcut(.cancelAction) }.padding().frame(width: 900, height: 620).localized()
        }
    }
}

struct FollowUpSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var draft: FollowUpDraft
    @State private var recipients = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Follow-up email", "מייל המשך")).font(Theme.heading)
            TextField(tr("To", "נמענים"), text: $recipients).field().environment(\.layoutDirection, .leftToRight)
            TextField(tr("Subject", "נושא"), text: $draft.subject).field()
            MarkdownEditor(text: $draft.body).background(Theme.surface, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
            Text(tr("The email opens in your mail app, and only you send it.", "המייל נפתח בתוכנת הדואר שלך, ורק אתה שולח אותו.")).font(Theme.small).foregroundStyle(Theme.muted)
            HStack {
                Button(tr("Cancel", "ביטול")) { dismiss() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Copy", "העתקה")) { model.copyText(draft.body, message: tr("Draft copied", "הטיוטה הועתקה")) }.buttonStyle(QuietButton())
                Button(tr("Open in Mail", "פתיחה בדואר")) { if let url = filled.mailtoURL { NSWorkspace.shared.open(url) }; dismiss() }.buttonStyle(FilledButton())
            }
        }.padding(20).frame(width: 560, height: 520).background(Theme.canvas).onAppear { recipients = draft.recipients.joined(separator: ", ") }
    }
    private var filled: FollowUpDraft { var out = draft; out.recipients = recipients.split(whereSeparator: { ",; ".contains($0) }).map(String.init); return out }
}
