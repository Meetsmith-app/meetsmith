import MeetsmithCore
import SwiftUI
import UniformTypeIdentifiers

struct SearchOverlay: View {
    @Environment(AppModel.self) private var model
    @State var query = ""
    @State private var person = ""
    @State private var company = ""
    @State private var days = 0
    @State private var selected = 0
    @FocusState private var focused: Bool
    private var filter: SearchFilter { SearchFilter(person: person.isEmpty ? nil : person, company: company.isEmpty ? nil : company, from: days == 0 ? nil : Date().addingTimeInterval(Double(-days) * 86400)) }
    private var hits: [SearchHit] { query.trimmingCharacters(in: .whitespaces).isEmpty ? [] : (try? model.store.search(query, filter: filter)) ?? [] }

    var body: some View {
        let found = hits
        ZStack(alignment: .top) {
            Color.black.opacity(0.28).ignoresSafeArea().onTapGesture { model.isSearching = false }.accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack { Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted); TextField(tr("Search titles, summaries, notes and transcripts", "חיפוש בכותרות, בסיכומים, בפתקים ובתמלולים"), text: $query).textFieldStyle(.plain).font(.system(size: 17)).focused($focused).onSubmit { open(found) }; IconButton(symbol: "xmark", label: tr("Close search", "סגירת החיפוש")) { model.isSearching = false } }.padding(.horizontal, 16).frame(height: 52)
                HStack {
                    Picker(tr("Person", "אדם"), selection: $person) { Text(tr("All people", "כל האנשים")).tag(""); ForEach(model.people.prefix(60)) { Text($0.displayName).tag($0.email) } }
                    Picker(tr("Company", "חברה"), selection: $company) { Text(tr("All companies", "כל החברות")).tag(""); ForEach(model.companies.prefix(60)) { Text($0.name).tag($0.domain) } }
                    Picker(tr("Time", "זמן"), selection: $days) { Text(tr("All time", "כל הזמן")).tag(0); Text(tr("Last week", "שבוע אחרון")).tag(7); Text(tr("Last month", "חודש אחרון")).tag(30); Text(tr("Last year", "שנה אחרונה")).tag(365) }
                }.labelsHidden().padding(.horizontal, 16).padding(.bottom, 10)
                Rectangle().fill(Theme.line).frame(height: 1)
                if query.isEmpty { Text(tr("You can also search part of a word", "אפשר לחפש גם חלק ממילה")).font(Theme.body).foregroundStyle(Theme.muted).padding(28) }
                else if found.isEmpty { Text(tr("Nothing found for \(query)", "לא נמצא כלום על \(query)")).font(Theme.body).foregroundStyle(Theme.muted).padding(28) } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(found.enumerated()), id: \.element.id) { index, hit in
                                Button { go(hit) } label: {
                                    VStack(alignment: .leading, spacing: 2) { HStack { Text(hit.title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink); Spacer(); Text("\(hit.kindLabel), \(Clock.shortDate(hit.started))").font(Theme.small).foregroundStyle(Theme.muted) }; BidiText(hit.snippet, font: Theme.small, color: Theme.muted).lineLimit(2) }
                                        .padding(.horizontal, 16).padding(.vertical, 8).background(index == selected ? Theme.raised : .clear).contentShape(.rect)
                                }.buttonStyle(.plain).accessibilityAddTraits(index == selected ? .isSelected : [])
                            }
                        }
                    }.frame(height: min(360, CGFloat(found.count) * 66))
                    Button(tr("Ask about the \(found.count) results", "שאלה על \(found.count) התוצאות")) { model.openChat(scope: .search(query)); model.screen = .chat; model.isSearching = false }.buttonStyle(QuietButton()).padding(10)
                }
            }.frame(maxWidth: 640).background(Theme.canvas, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line)).shadow(color: .black.opacity(0.18), radius: 24, y: 10).padding(.top, 60).padding(.horizontal, 16)
        }
        .onAppear { focused = true }.onChange(of: query) { selected = 0 }
        .onKeyPress(.downArrow) { selected = min(selected + 1, max(0, found.count - 1)); return .handled }
        .onKeyPress(.upArrow) { selected = max(0, selected - 1); return .handled }
        .onExitCommand { model.isSearching = false }
    }
    private func open(_ found: [SearchHit]) { if found.indices.contains(selected) { go(found[selected]) } }
    private func go(_ hit: SearchHit) { model.screen = .note(hit.noteID); model.isSearching = false }
}

struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @State private var choosing = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Import transcript", "ייבוא תמלול")).font(Theme.heading)
            Text(tr("SRT, VTT, TXT or Markdown files, or text pasted here. The transcript stays on your Mac, and the summary is written from it.", "קובצי SRT, VTT, TXT או Markdown, או טקסט שהודבק כאן. התמלול נשאר במחשב, והסיכום נכתב ממנו.")).font(Theme.body).foregroundStyle(Theme.muted)
            Button(tr("Choose files", "בחירת קבצים")) { choosing = true }.buttonStyle(FilledButton())
            TextField(tr("Heading", "כותרת"), text: $title).field()
            TextEditor(text: $text).font(Theme.body).scrollContentBackground(.hidden).padding(6).background(Theme.surface, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line)).accessibilityLabel(tr("Paste a transcript", "הדבקת תמלול"))
            HStack { Button(tr("Cancel", "ביטול")) { dismiss() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction); Spacer(); Button(tr("Import text", "ייבוא הטקסט")) { model.importText(text, title: title); dismiss() }.buttonStyle(QuietButton()).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }.padding(20).frame(width: 520, height: 440).background(Theme.canvas)
            .fileImporter(isPresented: $choosing, allowedContentTypes: TranscriptImporter.extensions.compactMap { UTType(filenameExtension: $0) }, allowsMultipleSelection: true) { result in if let files = try? result.get(), !files.isEmpty { dismiss(); model.importFiles(files) } }
    }
}
