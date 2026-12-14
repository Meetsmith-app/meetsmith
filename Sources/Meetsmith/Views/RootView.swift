import MeetsmithCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        GeometryReader { space in
            let narrow = space.size.width < 760
            HStack(spacing: 0) {
                if !narrow, model.settings.didOnboard { Sidebar().frame(width: 216); Rectangle().fill(Theme.line).frame(width: 1) }
                VStack(spacing: 0) {
                    if narrow, model.settings.didOnboard { NarrowBar() }
                    if let notice = model.notice { NoticeBar(notice: notice) }
                    if !model.settings.didOnboard { OnboardingView() } else { content }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.canvas)
        .overlay { if model.isSearching { SearchOverlay() } }
        .localized()
        .id(model.settings.language) // redraws every label in the new language
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .home: HomeView()
        case .note(let id): if let note = model.note(id) { NoteView(note: note).id(id) } else { StateMessage(symbol: "doc.questionmark", title: tr("Note not found", "הפתק לא נמצא"), text: tr("It may have been deleted.", "ייתכן שהוא נמחק."), button: tr("Go home", "לבית")) { model.screen = .home } }
        case .chat: ChatScreen()
        case .folder(let id): if let folder = model.folders.first(where: { $0.id == id }) { FolderView(folder: folder).id(id) } else { HomeView() }
        case .people: PeopleView()
        case .person(let email): ContactView(kind: .person(email)).id(email)
        case .companies: CompaniesView()
        case .company(let domain): ContactView(kind: .company(domain)).id(domain)
        case .recipes: RecipesView()
        case .templates: TemplatesView()
        case .tasks: TasksView()
        case .connections: ConnectionsView()
        case .context: ContextView()
        case .trash: TrashView()
        case .settings: SettingsView()
        }
    }
}

struct NoticeBar: View {
    @Environment(AppModel.self) private var model
    let notice: Notice
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill").foregroundStyle(notice.isError ? Theme.record : Theme.good).accessibilityHidden(true)
            Text(notice.text).font(.system(size: 13)).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
            IconButton(symbol: "xmark", label: tr("Close", "סגירה")) { model.notice = nil }
        }.padding(.horizontal, 16).padding(.vertical, 6).background(Theme.raised)
            .task(id: notice.id) { guard !notice.isError else { return }; try? await Task.sleep(for: .seconds(5)); if model.notice?.id == notice.id { model.notice = nil } }
    }
}

/// Shown when the window is docked beside a call.
struct NarrowBar: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 4) {
            IconButton(symbol: "house", label: tr("Home", "בית")) { model.screen = .home }
            IconButton(symbol: "magnifyingglass", label: tr("Search", "חיפוש")) { model.isSearching = true }
            Spacer()
            Mark(size: 18)
        }.padding(.horizontal, 12).padding(.vertical, 4).background(Theme.side)
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @State private var editedFolder: Folder?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) { Mark(size: 26); Wordmark(); Spacer() }.padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 12)
            Button { model.isSearching = true } label: {
                HStack { Image(systemName: "magnifyingglass"); Text(tr("Search", "חיפוש")); Spacer(); Text("⌘K").font(.system(size: 11)).environment(\.layoutDirection, .leftToRight) }
                    .font(.system(size: 13)).foregroundStyle(Theme.muted).padding(.horizontal, 10).frame(height: 30).background(Theme.surface, in: .rect(cornerRadius: 8)).contentShape(.rect)
            }.buttonStyle(.plain).padding(.horizontal, 10).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    row(tr("Home", "בית"), "house", .home)
                    row(tr("Questions", "שאלות"), "bubble.right", .chat) { model.openChat(scope: .all) }
                    row(tr("Tasks", "משימות"), "checklist", .tasks, count: model.tasks.filter { !$0.done }.count)
                    row(tr("People", "אנשים"), "person.2", .people)
                    row(tr("Companies", "חברות"), "building.2", .companies)
                    heading(tr("Folders", "תיקיות")) { editedFolder = Folder(name: "") }
                    if model.folders.isEmpty { Text(tr("No folders yet", "עוד אין תיקיות")).font(Theme.small).foregroundStyle(Theme.muted).padding(.horizontal, 12).padding(.vertical, 4) }
                    ForEach(ordered, id: \.folder.id) { item in row(item.folder.name, item.folder.favorite ? "star" : item.folder.symbol, .folder(item.folder.id), indent: item.depth) }
                    if !model.chats.isEmpty {
                        heading(tr("Recent questions", "שאלות אחרונות"))
                        ForEach(model.chats.prefix(4)) { chat in
                            Button { model.open(chat) } label: { label(chat.title, "text.bubble", active: model.screen == .chat && model.chatID == chat.id) }.buttonStyle(.plain)
                                .contextMenu { Button(tr("Delete", "מחיקה")) { model.change { try model.store.deleteChat(chat.id) } } }
                        }
                    }
                }.padding(.horizontal, 8)
            }
            VStack(alignment: .leading, spacing: 1) {
                Rectangle().fill(Theme.line).frame(height: 1).padding(.bottom, 6)
                row(tr("Recipes", "מתכונים"), "wand.and.sparkles", .recipes)
                row(tr("Summary templates", "תבניות סיכום"), "doc.text", .templates)
                row(tr("My context", "ההקשר שלי"), "person.text.rectangle", .context)
                row(tr("Connections and rules", "חיבורים וכללים"), "point.3.connected.trianglepath.dotted", .connections)
                row(tr("Trash", "אשפה"), "trash", .trash)
                row(tr("Settings", "הגדרות"), "gearshape", .settings)
            }.padding(8)
        }
        .background(Theme.side)
        .sheet(item: $editedFolder) { FolderEditor(folder: $0, isNew: true).localized() }
    }

    /// Children directly under their parent.
    private var ordered: [(folder: Folder, depth: Int)] {
        func below(_ parent: String?, _ depth: Int) -> [(folder: Folder, depth: Int)] { model.folders.filter { $0.parentID == parent }.flatMap { [(folder: $0, depth: depth)] + below($0.id, depth + 1) } }
        return below(nil, 0)
    }

    private func heading(_ text: String, add: (() -> Void)? = nil) -> some View {
        HStack { Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted); Spacer(); if let add { IconButton(symbol: "plus", label: tr("New folder", "תיקייה חדשה"), action: add) } }
            .padding(.horizontal, 10).frame(height: 30).padding(.top, 8)
    }
    private func label(_ text: String, _ symbol: String, active: Bool, count: Int = 0, indent: Int = 0) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 18).foregroundStyle(active ? Theme.accent : Theme.muted)
            Text(text).font(.system(size: 13, weight: active ? .semibold : .regular)).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer(minLength: 0)
            if count > 0 { Text("\(count)").font(Theme.small.monospacedDigit()).foregroundStyle(Theme.muted) }
        }.padding(.leading, CGFloat(indent) * 14).padding(.horizontal, 10).frame(height: 30).background(active ? Theme.surface : .clear, in: .rect(cornerRadius: 7)).contentShape(.rect)
    }
    private func row(_ text: String, _ symbol: String, _ screen: Screen, count: Int = 0, indent: Int = 0, before: @escaping () -> Void = {}) -> some View {
        Button { before(); model.screen = screen } label: { label(text, symbol, active: model.screen == screen, count: count, indent: indent) }.buttonStyle(.plain)
            .accessibilityAddTraits(model.screen == screen ? .isSelected : [])
    }
}
