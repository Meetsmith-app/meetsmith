import MeetsmithCore
import SwiftUI
import UniformTypeIdentifiers

struct FolderView: View {
    enum Tab: String, CaseIterable {
        case notes, people, files
        var label: String { switch self { case .notes: tr("Notes", "פתקים"); case .people: tr("People", "אנשים"); case .files: tr("Files", "קבצים") } }
    }
    @Environment(AppModel.self) private var model
    let folder: Folder
    @State var tab = Tab.notes
    @State private var editing = false
    @State private var adding = false
    @State private var importing = false
    @State private var deleting = false

    var body: some View {
        let _ = model.revision
        let notes = (try? model.store.notes(inFolder: folder.id)) ?? []
        Page(title: folder.name, subtitle: folder.details) {
            IconButton(symbol: folder.favorite ? "star.fill" : "star", label: folder.favorite ? tr("Remove from favorites", "הסרה מהמועדפים") : tr("Add to favorites", "הוספה למועדפים"), tint: folder.favorite ? Theme.mine : Theme.muted) { var changed = folder; changed.favorite.toggle(); model.change { try model.store.save(changed) } }
            Button(tr("Edit", "עריכה")) { editing = true }.buttonStyle(QuietButton())
            Button(tr("Add notes", "הוספת פתקים")) { adding = true }.buttonStyle(QuietButton())
            IconButton(symbol: "trash", label: tr("Delete folder", "מחיקת התיקייה")) { deleting = true }
        } content: {
            AskBar(scope: .folder(folder.id), placeholder: tr("Ask about what's in the folder", "שאלה על מה שיש בתיקייה"))
            Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
            switch tab {
            case .notes: NoteList(notes: notes, removeFrom: folder.id, empty: AnyView(StateMessage(symbol: "folder", title: tr("The folder is empty", "התיקייה ריקה"), text: tr("Add existing notes, or attach a meeting series so every new meeting lands here on its own.", "הוסף פתקים קיימים, או צרף סדרת פגישות כדי שכל פגישה חדשה תיכנס לבד."), button: tr("Add notes", "הוספת פתקים")) { adding = true })); rules
            case .people: PeopleSearch(people: (try? model.store.people(inFolder: folder.id)) ?? [])
            case .files: files
            }
        }
        .sheet(isPresented: $editing) { FolderEditor(folder: folder, isNew: false).localized() }
        .sheet(isPresented: $adding) { NotePicker(folder: folder, included: Set(notes.map(\.id))).localized() }
        .confirmationDialog(tr("Delete the folder \(folder.name)?", "למחוק את התיקייה \(folder.name)?"), isPresented: $deleting) { Button(tr("Delete folder", "מחיקת התיקייה"), role: .destructive) { model.screen = .home; model.change { try model.store.deleteFolder(folder.id) } } } message: { Text(tr("The notes themselves will stay.", "הפתקים עצמם יישארו.")) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .text], allowsMultipleSelection: true) { result in
            add((try? result.get()) ?? [])
        }
    }

    @ViewBuilder private var rules: some View {
        let rules = (try? model.store.rules(folderID: folder.id)) ?? []
        if !rules.isEmpty { Card { VStack(alignment: .leading, spacing: 4) { Text(tr("Meetings that land here on their own", "פגישות שנכנסות לבד")).font(.system(size: 13, weight: .semibold)); ForEach(rules) { rule in HStack { Text(rule.label.isEmpty ? tr("Meeting series", "סדרת פגישות") : rule.label).font(Theme.body); Spacer(); IconButton(symbol: "xmark", label: tr("Detach", "ביטול הצירוף")) { model.change { try model.store.deleteRule(rule.id) } } } } } } }
    }
    private func add(_ urls: [URL]) {
        for url in urls {
            if let text = try? String(contentsOf: url, encoding: .utf8) { model.change { try model.store.save(FolderFile(folderID: folder.id, name: url.lastPathComponent, text: text)) } } else { model.notice = Notice(text: tr("Only text files can be added. \(url.lastPathComponent) wasn't added.", "אפשר להוסיף רק קובצי טקסט. \(url.lastPathComponent) לא נוסף.").rtl, isError: true) }
        }
    }
    private func add(_ text: String) {
        guard let first = text.split(whereSeparator: \.isNewline).first else { return }
        model.change { try model.store.save(FolderFile(folderID: folder.id, name: String(first.prefix(40)), text: text)) }
    }
    private var files: some View {
        let files = (try? model.store.files(folderID: folder.id)) ?? []
        return VStack(alignment: .leading, spacing: 10) {
            if files.isEmpty { StateMessage(symbol: "doc.badge.plus", title: tr("No files", "אין קבצים"), text: tr("Text files you add here are used in answers about the folder. You can also drag a file here, or paste text.", "קובצי טקסט שתוסיף כאן ישמשו את התשובות על התיקייה. אפשר גם לגרור לכאן קובץ, או להדביק טקסט."), button: tr("Add file", "הוספת קובץ")) { importing = true } } else {
                Button(tr("Add file", "הוספת קובץ")) { importing = true }.buttonStyle(QuietButton())
                Text(tr("You can also drag a file here, or paste text.", "אפשר גם לגרור לכאן קובץ, או להדביק טקסט.")).font(Theme.small).foregroundStyle(Theme.muted)
                ForEach(files) { file in HStack { Image(systemName: "doc.text").foregroundStyle(Theme.muted); Text(file.name).font(Theme.body); Spacer(); Text(tr("\(file.text.count) characters", "\(file.text.count) תווים")).font(Theme.small).foregroundStyle(Theme.muted); IconButton(symbol: "trash", label: tr("Delete \(file.name)", "מחיקת \(file.name)")) { model.change { try model.store.deleteFile(file.id) } } } }
            }
            PasteButton(payloadType: String.self) { texts in Task { @MainActor in texts.forEach(add) } }.labelStyle(.titleAndIcon)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            .dropDestination(for: URL.self) { urls, _ in add(urls); return !urls.isEmpty }
    }
}

struct FolderEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var folder: Folder
    let isNew: Bool
    private let symbols = ["folder", "briefcase", "building.2", "person.2", "lightbulb", "cart", "book", "wrench.and.screwdriver", "chart.bar", "heart", "flag", "graduationcap"]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? tr("New folder", "תיקייה חדשה") : tr("Edit folder", "עריכת תיקייה")).font(Theme.heading)
            TextField(tr("Name", "שם"), text: $folder.name).field()
            TextField(tr("Description, also used for answers", "תיאור, משמש גם לתשובות"), text: $folder.details, axis: .vertical).lineLimit(2...4).field()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 12), spacing: 4) { ForEach(symbols, id: \.self) { symbol in Button { folder.symbol = symbol } label: { Image(systemName: symbol).frame(width: 32, height: 30).background(folder.symbol == symbol ? Theme.raised : .clear, in: .rect(cornerRadius: 6)).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel(symbol).accessibilityAddTraits(folder.symbol == symbol ? .isSelected : []) } }
            Picker(tr("Inside", "בתוך"), selection: $folder.parentID) { Text(tr("None", "ללא")).tag(String?.none); ForEach(model.folders.filter { $0.id != folder.id }) { Text($0.name).tag(Optional($0.id)) } }.frame(maxWidth: 280)
            HStack { Button(tr("Cancel", "ביטול")) { dismiss() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction); Spacer(); Button(tr("Save", "שמירה")) { model.change { try model.store.save(folder) }; if isNew { model.screen = .folder(folder.id) }; dismiss() }.buttonStyle(FilledButton()).keyboardShortcut(.defaultAction).disabled(folder.name.trimmingCharacters(in: .whitespaces).isEmpty) }
        }.padding(20).frame(width: 500).background(Theme.canvas)
    }
}

struct NotePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let folder: Folder, included: Set<String>
    @State private var chosen: Set<String> = []
    @State private var query = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Add notes to \(folder.name)", "הוספת פתקים אל \(folder.name)")).font(Theme.heading)
            TextField(tr("Search", "חיפוש"), text: $query).field()
            List(model.notes.filter { !included.contains($0.id) && (query.isEmpty || $0.displayTitle.localizedCaseInsensitiveContains(query)) }) { note in
                Toggle(isOn: Binding(get: { chosen.contains(note.id) }, set: { if $0 { chosen.insert(note.id) } else { chosen.remove(note.id) } })) { VStack(alignment: .leading) { Text(note.displayTitle); Text(Clock.shortDate(note.started)).font(Theme.small).foregroundStyle(Theme.muted) } }
            }.scrollContentBackground(.hidden)
            HStack { Button(tr("Cancel", "ביטול")) { dismiss() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction); Spacer(); Button(tr("Add", "הוספה")) { model.change { for id in chosen { try model.store.addNote(id, toFolder: folder.id) } }; dismiss() }.buttonStyle(FilledButton()).disabled(chosen.isEmpty) }
        }.padding(20).frame(width: 480, height: 460).background(Theme.canvas)
    }
}

struct PersonList: View {
    @Environment(AppModel.self) private var model
    let people: [Person]
    var body: some View {
        if people.isEmpty { StateMessage(symbol: "person.2", title: tr("No people yet", "עוד אין אנשים"), text: tr("Attendees from your calendar show up here after your first meeting with them.", "משתתפים מהיומן יופיעו כאן אחרי הפגישה הראשונה איתם.")) }
        VStack(spacing: 0) {
            ForEach(people) { person in
                Button { model.screen = .person(person.email) } label: {
                    HStack(spacing: 12) {
                        Text(person.displayName.prefix(1).uppercased()).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent).frame(width: 32, height: 32).background(Theme.raised, in: .circle)
                        VStack(alignment: .leading, spacing: 1) { Text(person.displayName).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink); Text(person.email).font(Theme.small).foregroundStyle(Theme.muted) }
                        Spacer()
                        Text([person.noteCount == 1 ? tr("1 meeting", "פגישה אחת") : tr("\(person.noteCount) meetings", "\(person.noteCount) פגישות"), person.lastMet.map { tr("Last \(Clock.shortDate($0))", "לאחרונה \(Clock.shortDate($0))") } ?? ""].filter { !$0.isEmpty }.joined(separator: " \u{200F}· ")).font(Theme.small).foregroundStyle(Theme.muted)
                    }.frame(minHeight: 48).contentShape(.rect)
                }.buttonStyle(.plain)
            }
        }
    }
}

struct PeopleSearch: View {
    let people: [Person]
    @State private var query = ""
    var body: some View {
        if !people.isEmpty { TextField(tr("Search by name or address", "חיפוש לפי שם או כתובת"), text: $query).field().frame(maxWidth: 320) }
        PersonList(people: people.filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) || $0.email.localizedCaseInsensitiveContains(query) })
    }
}

struct PeopleView: View {
    @Environment(AppModel.self) private var model
    var body: some View { Page(title: tr("People", "אנשים")) { EmptyView() } content: { PeopleSearch(people: model.people) } }
}

struct CompaniesView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Page(title: tr("Companies", "חברות"), subtitle: tr("By attendees' email addresses", "לפי הכתובות של המשתתפים")) { EmptyView() } content: {
            if model.companies.isEmpty { StateMessage(symbol: "building.2", title: tr("No companies yet", "עוד אין חברות"), text: tr("A company shows up here after a meeting with someone whose address belongs to it.", "חברה מופיעה כאן אחרי פגישה עם מישהו שהכתובת שלו שייכת אליה.")) }
            VStack(spacing: 0) { ForEach(model.companies) { company in Button { model.screen = .company(company.domain) } label: { HStack { VStack(alignment: .leading, spacing: 1) { Text(company.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink); Text(company.domain).font(Theme.small).foregroundStyle(Theme.muted) }; Spacer(); Text(company.noteCount == 1 ? tr("1 meeting", "פגישה אחת") : tr("\(company.noteCount) meetings", "\(company.noteCount) פגישות")).font(Theme.small).foregroundStyle(Theme.muted) }.frame(minHeight: 48).contentShape(.rect) }.buttonStyle(.plain) } }
        }
    }
}

struct ContactView: View {
    enum Kind { case person(String), company(String) }
    @Environment(AppModel.self) private var model
    let kind: Kind
    var body: some View {
        let _ = model.revision
        switch kind {
        case .person(let email):
            let person = model.people.first { $0.email == email }, domain = email.split(separator: "@").last.map(String.init) ?? ""
            Page(title: person?.displayName ?? email, subtitle: email) {
                if model.companies.contains(where: { $0.domain == domain }) { Button(domain) { model.screen = .company(domain) }.buttonStyle(QuietButton()) }
            } content: {
                AskBar(scope: .person(email), placeholder: tr("Ask about meetings with \(person?.displayName ?? email)", "שאלה על הפגישות עם \(person?.displayName ?? email)"))
                NoteList(notes: (try? model.store.notes(withPerson: email)) ?? [], empty: AnyView(StateMessage(symbol: "person", title: tr("No meetings yet", "עוד אין פגישות"), text: tr("Meetings with \(person?.displayName ?? email) will show up here.", "פגישות עם \(person?.displayName ?? email) יופיעו כאן."))))
            }
        case .company(let domain):
            Page(title: model.companies.first { $0.domain == domain }?.name ?? domain, subtitle: domain) { EmptyView() } content: {
                AskBar(scope: .company(domain), placeholder: tr("Ask about meetings with this company", "שאלה על הפגישות עם החברה"))
                Text(tr("People", "אנשים")).font(Theme.heading)
                PersonList(people: model.people.filter { $0.email.hasSuffix("@" + domain) })
                Text(tr("Meetings", "פגישות")).font(Theme.heading)
                NoteList(notes: (try? model.store.notes(withCompany: domain)) ?? [])
            }
        }
    }
}
