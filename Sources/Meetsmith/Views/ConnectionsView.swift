import MeetsmithCore
import SwiftUI

struct ConnectionsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Automation?
    var body: some View {
        let _ = model.revision
        let rules = (try? model.store.automations()) ?? [], failed = ((try? model.store.runs()) ?? []).filter { $0.error != nil }
        Page(title: tr("Connections and rules", "חיבורים וכללים")) { Button(tr("New rule", "כלל חדש")) { editing = Automation(name: "", filter: .everyMeeting, action: .webhook("")) }.buttonStyle(FilledButton()) } content: {
            Text(tr("What happens after every summary", "מה קורה אחרי כל סיכום")).font(Theme.heading).foregroundStyle(Theme.ink)
            if rules.isEmpty { Text(tr("No rules yet. A rule can move notes to a folder, save them as Markdown, or send them to your own address.", "עוד אין כללים. כלל יכול להעביר פתקים לתיקייה, לשמור אותם כ-Markdown או לשלוח אותם לכתובת שלך.")).font(Theme.body).foregroundStyle(Theme.muted) }
            ForEach(rules) { rule in
                Card(padding: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) { Text(rule.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink); Text(describe(rule)).font(Theme.small).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity, alignment: .leading)
                        IconButton(symbol: rule.locked ? "lock.fill" : "lock.open", label: rule.locked ? tr("Unlock", "ביטול הנעילה") : tr("Lock against changes", "נעילה נגד שינוי")) { var changed = rule; changed.locked.toggle(); model.change { try model.store.save(changed) } }
                        IconButton(symbol: "pencil", label: tr("Edit \(rule.name)", "עריכת \(rule.name)")) { editing = rule }.disabled(rule.locked)
                        IconButton(symbol: "trash", label: tr("Delete \(rule.name)", "מחיקת \(rule.name)")) { model.change { try model.store.deleteAutomation(rule.id) } }.disabled(rule.locked)
                        Toggle(rule.name, isOn: Binding(get: { rule.enabled }, set: { on in var changed = rule; changed.enabled = on; model.change { try model.store.save(changed) } })).labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(rule.locked)
                    }
                }
            }
            ForEach(failed, id: \.self) { run in Strip(symbol: "exclamationmark.triangle", text: tr("\(model.note(run.noteID)?.displayTitle ?? "Note"): \(run.error ?? "")", "\(model.note(run.noteID)?.displayTitle ?? "פתק"): \(run.error ?? "")"), tint: Theme.record, button: tr("Try again", "ניסיון נוסף")) { Task { await model.retryAutomations(noteID: run.noteID) } } }

            Text(tr("Markdown folder", "תיקיית Markdown")).font(Theme.heading).foregroundStyle(Theme.ink)
            Card {
                HStack {
                    VStack(alignment: .leading, spacing: 2) { Text(model.settings.markdownFolder ?? tr("Off", "כבוי")).font(Theme.body).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle); Text(tr("Every summary is also saved as a file, for example inside Obsidian or iCloud Drive. An updated note replaces its file.", "כל סיכום נשמר גם כקובץ, למשל בתוך Obsidian או iCloud Drive. פתק שהתעדכן מחליף את הקובץ שלו.")).font(Theme.small).foregroundStyle(Theme.muted) }
                    Spacer()
                    if model.settings.markdownFolder != nil { Button(tr("Turn off", "כיבוי")) { model.settings.markdownFolder = nil }.buttonStyle(QuietButton()) }
                    Button(tr("Choose folder", "בחירת תיקייה")) { if let path = model.pickFolder() { model.settings.markdownFolder = path } }.buttonStyle(QuietButton())
                }
            }

            Text(tr("Access from Claude apps", "גישה מאפליקציות Claude")).font(Theme.heading).foregroundStyle(Theme.ink)
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("A local, read-only MCP server. It runs only when you add it, and it opens no network connection.", "שרת MCP מקומי לקריאה בלבד. הוא רץ רק כשאתה מוסיף אותו, ולא פותח חיבור לרשת.")).font(Theme.body).foregroundStyle(Theme.muted)
                    Text(command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).environment(\.layoutDirection, .leftToRight).frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Theme.raised, in: .rect(cornerRadius: 6))
                    Button(tr("Copy the command", "העתקת הפקודה")) { model.copyText(command, message: tr("Command copied. Paste it in Terminal.", "הפקודה הועתקה. הדבק אותה במסוף.")) }.buttonStyle(QuietButton())
                }
            }
        }.sheet(item: $editing) { AutomationEditor(rule: $0).localized() }
    }
    private var command: String { "claude mcp add meetsmith -- \"\(Bundle.main.executablePath ?? "Meetsmith")\" --mcp" }
    private func describe(_ rule: Automation) -> String {
        let when = switch rule.filter { case .everyMeeting: tr("Any meeting", "כל פגישה"); case .guest(let email): tr("Meeting with \(email)", "פגישה עם \(email)"); case .company(let domain): tr("Meeting with \(domain)", "פגישה עם \(domain)"); case .titleContains(let text): tr("When the title contains \(text)", "כשבכותרת יש \(text)"); case .series: tr("Meeting series", "סדרת פגישות") }
        let what = switch rule.action { case .addToFolder(let id): tr("Goes to the folder \(model.folders.first { $0.id == id }?.name ?? "that was deleted")", "נכנסת לתיקייה \(model.folders.first { $0.id == id }?.name ?? "שנמחקה")"); case .webhook(let url): tr("Is sent to \(url)", "נשלחת אל \(url)"); case .saveMarkdown(let path): tr("Is saved in \(path)", "נשמרת ב-\(path)") }
        return "\(when), \(what)"
    }
}

struct AutomationEditor: View {
    enum When: String, CaseIterable {
        case every, guest, company, title
        var label: String { switch self { case .every: tr("Any meeting", "כל פגישה"); case .guest: tr("A specific attendee", "משתתף מסוים"); case .company: tr("A specific company", "חברה מסוימת"); case .title: tr("A word in the title", "מילה בכותרת") } }
    }
    enum What: String, CaseIterable {
        case folder, webhook, markdown
        var label: String { switch self { case .folder: tr("Add to folder", "הוספה לתיקייה"); case .webhook: tr("Send to an address", "שליחה לכתובת"); case .markdown: tr("Save as a file", "שמירה כקובץ") } }
    }
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var rule: Automation
    @State private var when = When.every
    @State private var what = What.folder
    @State private var value = ""
    @State private var folder = ""
    @State private var address = ""
    @State private var path = ""
    @State private var problem = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Rule", "כלל")).font(Theme.heading)
            TextField(tr("Rule name", "שם הכלל"), text: $rule.name).field()
            Picker(tr("When", "מתי"), selection: $when) { ForEach(When.allCases, id: \.self) { Text($0.label).tag($0) } }
            if when != .every { TextField(when == .guest ? tr("Email address", "כתובת מייל") : when == .company ? tr("Domain, for example example.com", "דומיין, למשל example.com") : tr("Word", "מילה"), text: $value).field() }
            Picker(tr("What to do", "מה לעשות"), selection: $what) { ForEach(What.allCases, id: \.self) { Text($0.label).tag($0) } }
            switch what {
            case .folder: Picker(tr("Folder", "תיקייה"), selection: $folder) { Text(tr("Choose", "בחירה")).tag(""); ForEach(model.folders) { Text($0.name).tag($0.id) } }
            case .webhook: TextField("https://", text: $address).field().environment(\.layoutDirection, .leftToRight); Text(tr("The summary and tasks are sent to this address after every matching meeting. The transcript is never sent.", "הסיכום והמשימות יישלחו לכתובת הזו אחרי כל פגישה מתאימה. התמלול לא נשלח.")).font(Theme.small).foregroundStyle(Theme.muted)
            case .markdown: HStack { Text(path.isEmpty ? tr("No folder chosen", "לא נבחרה תיקייה") : path).font(Theme.small).lineLimit(1); Spacer(); Button(tr("Choose", "בחירה")) { path = model.pickFolder() ?? path }.buttonStyle(QuietButton()) }
            }
            if !problem.isEmpty { Text(problem).font(Theme.small).foregroundStyle(Theme.record) }
            HStack { Button(tr("Cancel", "ביטול")) { dismiss() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction); Spacer(); Button(tr("Save", "שמירה"), action: save).buttonStyle(FilledButton()).disabled(rule.name.isEmpty || (when != .every && value.isEmpty)) }
        }.padding(20).frame(width: 460).background(Theme.canvas).onAppear(perform: load)
    }
    private func load() {
        switch rule.filter { case .everyMeeting, .series: when = .every; case .guest(let text): when = .guest; value = text; case .company(let text): when = .company; value = text; case .titleContains(let text): when = .title; value = text }
        switch rule.action { case .addToFolder(let id): what = .folder; folder = id; case .webhook(let text): address = text; what = text.isEmpty ? .folder : .webhook; case .saveMarkdown(let text): what = .markdown; path = text }
    }
    private func save() {
        let text = value.trimmingCharacters(in: .whitespaces)
        if case .series = rule.filter, when == .every {} else { rule.filter = switch when { case .every: .everyMeeting; case .guest: .guest(text); case .company: .company(text); case .title: .titleContains(text) } }
        switch what {
        case .folder: guard !folder.isEmpty else { problem = tr("Choose a folder", "צריך לבחור תיקייה"); return }; rule.action = .addToFolder(folder)
        case .webhook: do { _ = try HTTPWebhook.validate(address); rule.action = .webhook(address) } catch { problem = error.localizedDescription; return }
        case .markdown: guard !path.isEmpty else { problem = tr("Choose a folder", "צריך לבחור תיקייה"); return }; rule.action = .saveMarkdown(path)
        }
        model.change { try model.store.save(rule) }
        dismiss()
    }
}
