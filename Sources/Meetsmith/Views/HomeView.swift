import MeetsmithCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false

    var body: some View {
        Page(title: greeting, subtitle: Clock.longDate(Date())) {
            Button { importing = true } label: { Label(tr("Import", "ייבוא"), systemImage: "square.and.arrow.down") }.buttonStyle(QuietButton())
            Button { newNote() } label: { Label(tr("New note", "פתק חדש"), systemImage: "square.and.pencil") }.buttonStyle(QuietButton())
            Button { Task { await model.toggleRecording() } } label: { Label(model.recording == nil ? tr("Record", "תיעוד") : tr("Stop", "עצירה"), systemImage: model.recording == nil ? "record.circle" : "stop.fill") }
                .buttonStyle(FilledButton(tint: Theme.record, text: Theme.onRecord))
        } content: {
            if !model.isOnline { Strip(symbol: "wifi.slash", text: tr("No internet connection. Recording and transcription work as usual, and summaries will be written when you're back online.", "אין חיבור לאינטרנט. תיעוד ותמלול עובדים כרגיל, והסיכומים ייכתבו כשהחיבור יחזור."), tint: Theme.mine) }
            if !model.speechInstalled { Strip(symbol: "waveform.badge.exclamationmark", text: tr("The \(localeName) transcription model isn't installed on this Mac yet.", "מודל התמלול של \(localeName) עדיין לא מותקן במחשב."), tint: Theme.mine, button: tr("Install", "התקנה")) { model.installSpeech() } }
            UpcomingSection()
            AskBar(scope: .all, placeholder: tr("What do you want to know from your meetings?", "מה תרצה לדעת מהפגישות שלך?"))
            NoteList(notes: model.notes, empty: AnyView(StateMessage(symbol: "waveform", title: tr("Your meetings will show up here", "כאן יופיעו הפגישות שלך"), text: tr("Meetsmith records a conversation, transcribes it on your Mac and writes a summary. You can start without a calendar.", "Meetsmith מתעד שיחה, מתמלל אותה במחשב שלך וכותב סיכום. אפשר להתחיל גם בלי יומן."), button: tr("First recording", "תיעוד ראשון")) { Task { await model.startRecording() } }))
        }
        .sheet(isPresented: $importing) { ImportSheet().localized() }
    }
    private var localeName: String { L10n.locale.localizedString(forIdentifier: model.settings.transcriptLocale) ?? "" }
    private var greeting: String {
        let name = model.settings.profile.name.split(separator: " ").first.map { ", \($0)" } ?? ""
        let hour = Calendar.current.component(.hour, from: Date())
        return (hour < 5 ? tr("Good night", "לילה טוב") : hour < 12 ? tr("Good morning", "בוקר טוב") : hour < 18 ? tr("Good afternoon", "צהריים טובים") : tr("Good evening", "ערב טוב")) + name
    }
    private func newNote() {
        let note = Note(started: Date(), ended: Date())
        model.change { try model.store.save(note) }
        model.screen = .note(note.id)
    }
}

struct UpcomingSection: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        switch model.calendarAccess {
        case .notAsked: Card { StateMessage(symbol: "calendar", title: tr("Calendar isn't connected yet", "היומן עוד לא מחובר"), text: tr("Meetsmith reads your Mac's calendars, including Google and Outlook accounts set up there, to suggest recording on time.", "Meetsmith קורא את היומנים של המק, כולל Google ו-Outlook שמוגדרים בו, כדי להציע תיעוד בזמן."), button: tr("Connect calendar", "חיבור היומן")) { Task { await model.connectCalendar() } } }
        case .denied: Strip(symbol: "calendar.badge.exclamationmark", text: tr("No calendar access. Manual recording and microphone detection keep working.", "אין הרשאה ליומן. תיעוד ידני וזיהוי לפי מיקרופון ממשיכים לעבוד."), tint: Theme.mine, button: tr("Open Settings", "פתיחת ההגדרות")) { SystemSettings.open(.calendar) }
        case .granted:
            if case .stale(let last, _) = model.calendarState { Strip(symbol: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90", text: tr("The calendar didn't update. Showing data from \(last.map(Clock.time) ?? "last time").", "היומן לא התעדכן. מוצגים הנתונים מ-\(last.map(Clock.time) ?? "הפעם האחרונה")."), tint: Theme.mine, button: tr("Try again", "ניסיון נוסף")) { Task { await model.syncCalendar(force: true) } } }
            if model.agenda.today.isEmpty, model.agenda.tomorrow.isEmpty {
                Text(model.calendarState == .syncing ? tr("Reading the calendar…", "קורא את היומן…") : tr("No more meetings today or tomorrow", "אין עוד פגישות היום ומחר")).font(Theme.body).foregroundStyle(Theme.muted)
            } else {
                Card(padding: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(model.agenda.today) { AgendaRow(item: $0) }
                        if !model.agenda.tomorrow.isEmpty {
                            Text(tr("Tomorrow", "מחר")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted).padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
                            ForEach(model.agenda.tomorrow) { AgendaRow(item: $0) }
                        }
                    }
                }
            }
        }
    }
}

struct AgendaRow: View {
    @Environment(AppModel.self) private var model
    let item: AgendaItem
    @State private var open = false
    private var isNow: Bool { model.agenda.current?.id == item.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(Clock.time(item.event.start)).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(isNow ? Theme.accent : Theme.muted).frame(width: 44, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    TitleText(item.event.title)
                    Text(details.rtl).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                }
                if !item.event.others.isEmpty { IconButton(symbol: "text.magnifyingglass", label: tr("Brief", "תדריך")) { open.toggle(); if open, model.briefs[item.event.id] == nil { Task { await model.makeBrief(item.event) } } } }
                if item.canJoin { Button(tr("Join and record", "הצטרפות ותיעוד")) { Task { await model.startRecording(event: item.event, openLink: true) } }.buttonStyle(FilledButton()) }
                else if isNow { Button(tr("Record", "תיעוד")) { Task { await model.startRecording(event: item.event) } }.buttonStyle(QuietButton()) }
            }.padding(.horizontal, 10).frame(minHeight: 48)
            if open { BriefCard(event: item.event).padding(.horizontal, 10).padding(.bottom, 10) }
        }
    }
    private var details: String {
        let people = item.event.others.prefix(3).map(\.displayName).joined(separator: ", ")
        return [isNow ? AgendaPlanner.remaining(item.event, now: Date()) : "", people, item.event.link?.platform.label ?? ""].filter { !$0.isEmpty }.joined(separator: " \u{200F}· ")
    }
}

struct NoteList: View {
    @Environment(AppModel.self) private var model
    let notes: [Note]
    var removeFrom: String?
    var empty: AnyView?

    private var days: [(day: Date, notes: [Note])] {
        Dictionary(grouping: notes) { Calendar.current.startOfDay(for: $0.started) }.map { (day: $0.key, notes: $0.value) }.sorted { $0.day > $1.day }
    }
    var body: some View {
        if notes.isEmpty { empty }
        LazyVStack(alignment: .leading, spacing: 16) {
            ForEach(days, id: \.day) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(heading(group.day)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.muted).accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) { ForEach(group.notes) { NoteRow(note: $0, removeFrom: removeFrom) } }
                }
            }
        }
    }
    private func heading(_ day: Date) -> String { Calendar.current.isDateInToday(day) ? tr("Today", "היום") : Calendar.current.isDateInYesterday(day) ? tr("Yesterday", "אתמול") : Clock.longDate(day) }
}

struct NoteRow: View {
    @Environment(AppModel.self) private var model
    let note: Note
    var removeFrom: String?
    @State private var hovering = false

    var body: some View {
        Button { model.screen = .note(note.id) } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 2).fill(model.recording?.noteID == note.id ? Theme.record : note.event == nil ? Theme.line : Theme.accent).frame(width: 3, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    TitleText(note.displayTitle)
                    Text(details.rtl).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                }
                if note.keepForever { Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(Theme.muted).help(tr("Transcript kept forever", "התמלול נשמר לתמיד")) }
                Text(Clock.time(note.started)).font(Theme.small.monospacedDigit()).foregroundStyle(Theme.muted)
            }.padding(.horizontal, 8).frame(minHeight: 46).background(hovering ? Theme.raised : .clear, in: .rect(cornerRadius: 8)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hovering = $0 }
            .contextMenu {
                FolderMenu(note: note)
                if let removeFrom { Button(tr("Remove from folder", "הוצאה מהתיקייה")) { model.change { try model.store.removeNote(note.id, fromFolder: removeFrom) } } }
                Button(tr("Move to Trash", "העברה לאשפה")) { model.moveToTrash(note) }
            }
    }
    private var details: String {
        if model.recording?.noteID == note.id { return tr("Recording now", "מתועד עכשיו") }
        switch model.summaryStates[note.id] { case .waiting, .writing: return tr("Writing the summary…", "הסיכום נכתב…"); case .failed: return tr("Summary failed", "הסיכום נכשל"); case nil: break }
        let people = (note.event?.others ?? []).prefix(3).map(\.displayName).joined(separator: ", ")
        let length = note.ended.map { Int($0.timeIntervalSince(note.started) / 60) } ?? 0
        return [people, length > 0 ? tr("\(length) min", "\(length) דק׳") : ""].filter { !$0.isEmpty }.joined(separator: " \u{200F}· ")
    }
}

struct FolderMenu: View {
    @Environment(AppModel.self) private var model
    let note: Note
    var body: some View {
        Menu(tr("Add to folder", "הוספה לתיקייה")) {
            if model.folders.isEmpty { Text(tr("No folders yet", "עוד אין תיקיות")) }
            ForEach(model.folders) { folder in Button(folder.name) { model.change { try model.store.addNote(note.id, toFolder: folder.id) } } }
        }
        if let series = note.event?.seriesID {
            Menu(tr("Always attach this series", "תמיד לצרף את הסדרה הזו")) { ForEach(model.folders) { folder in Button(folder.name) { model.change { try model.store.save(FolderRule(folderID: folder.id, kind: .series, value: series, label: note.displayTitle)) } } } }
        }
    }
}
