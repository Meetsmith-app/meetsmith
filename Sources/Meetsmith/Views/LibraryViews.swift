import MeetsmithCore
import SwiftUI

struct TemplatesView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Template?
    var body: some View {
        Page(title: tr("Summary templates", "תבניות סיכום"), subtitle: tr("Any meeting can be summarized with several templates, and each is saved separately", "כל פגישה אפשר לסכם בכמה תבניות, וכל אחת נשמרת בנפרד")) {
            Button(tr("New template", "תבנית חדשה")) { editing = Template(name: "", context: "", sections: [.init(heading: "", guidance: "")]) }.buttonStyle(FilledButton())
        } content: {
            ForEach(model.templates) { template in
                Card {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack { Text(template.name).font(Theme.heading).foregroundStyle(Theme.ink); if template.id == model.settings.defaultTemplateID { Text(tr("Default", "ברירת המחדל")).font(Theme.small).foregroundStyle(Theme.good) } }
                            Text(template.context).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(2)
                            Text(template.sections.map(\.heading).joined(separator: " \u{200F}· ")).font(Theme.small).foregroundStyle(Theme.muted)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Menu {
                            Button(tr("Default", "ברירת מחדל")) { model.settings.defaultTemplateID = template.id }
                            Button(template.isBuiltin ? tr("Copy to edit", "עותק לעריכה") : tr("Edit", "עריכה")) { editing = template.isBuiltin ? Template(name: template.name + tr(", copy", ", עותק"), context: template.context, sections: template.sections) : template }
                            if !template.isBuiltin { Button(tr("Delete", "מחיקה"), role: .destructive) { if model.settings.defaultTemplateID == template.id { model.settings.defaultTemplateID = "builtin.general" }; model.change { try model.store.deleteTemplate(template.id) } } }
                        } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("Actions for \(template.name)", "פעולות על \(template.name)"))
                    }
                }
            }
        }.sheet(item: $editing) { TemplateEditor(template: $0).localized() }
    }
}

struct TemplateEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var template: Template
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(tr("Template name", "שם התבנית"), text: $template.name).field()
            TextField(tr("What kind of meeting it is and what matters in it", "באיזו פגישה מדובר ומה חשוב בה"), text: $template.context, axis: .vertical).lineLimit(2...4).field()
            ScrollView {
                VStack(spacing: 10) {
                    ForEach($template.sections) { $section in
                        HStack(alignment: .top) {
                            VStack(spacing: 5) { TextField(tr("Section heading", "כותרת הסעיף"), text: $section.heading).field(); TextField(tr("What to write in it", "מה לכתוב בו"), text: $section.guidance, axis: .vertical).lineLimit(1...3).field() }
                            VStack(spacing: 0) {
                                IconButton(symbol: "chevron.up", label: tr("Up", "למעלה")) { move(section.id, -1) }
                                IconButton(symbol: "chevron.down", label: tr("Down", "למטה")) { move(section.id, 1) }
                                IconButton(symbol: "trash", label: tr("Delete section", "מחיקת הסעיף")) { template.sections.removeAll { $0.id == section.id } }
                            }
                        }
                    }
                }
            }
            Button(tr("Add section", "הוספת סעיף")) { template.sections.append(.init(heading: "", guidance: "")) }.buttonStyle(QuietButton())
            HStack { Button(tr("Cancel", "ביטול")) { dismiss() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction); Spacer(); Button(tr("Save", "שמירה")) { var clean = template; clean.sections.removeAll { $0.heading.isEmpty }; model.change { try model.store.save(clean) }; dismiss() }.buttonStyle(FilledButton()).disabled(template.name.isEmpty || template.sections.allSatisfy(\.heading.isEmpty)) }
        }.padding(20).frame(width: 560, height: 560).background(Theme.canvas)
    }
    private func move(_ id: String, _ step: Int) { guard let index = template.sections.firstIndex(where: { $0.id == id }), template.sections.indices.contains(index + step) else { return }; template.sections.swapAt(index, index + step) }
}

struct RecipesView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Recipe?
    var body: some View {
        Page(title: tr("Recipes", "מתכונים"), subtitle: tr("Ready-made questions to run on a meeting, a folder or everything", "שאלות מוכנות שאפשר להפעיל על פגישה, תיקייה או הכול")) {
            if let gone = deleted.first { Button(tr("Restore \(gone.name)", "שחזור \(gone.name)")) { var back = gone; back.deleted = false; model.change { try model.store.save(back) } }.buttonStyle(QuietButton()) }
            Button(tr("New recipe", "מתכון חדש")) { editing = Recipe(name: "", details: "", prompt: "", phase: .after) }.buttonStyle(FilledButton())
        } content: {
            ForEach(Recipe.Phase.allCases, id: \.self) { phase in
                let items = model.recipes.filter { $0.phase == phase }
                if !items.isEmpty {
                    Text(phase.label).font(Theme.heading).foregroundStyle(Theme.ink)
                    VStack(spacing: 0) {
                        ForEach(items) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) { Text(item.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink); Text(item.details).font(Theme.small).foregroundStyle(Theme.muted) }
                                Spacer()
                                Button(tr("Run", "הפעלה")) { model.openChat(scope: .all); model.screen = .chat; model.ask("", recipe: item) }.buttonStyle(QuietButton())
                                IconButton(symbol: "pencil", label: tr("Edit \(item.name)", "עריכת \(item.name)")) { editing = item }
                                IconButton(symbol: "trash", label: tr("Delete \(item.name)", "מחיקת \(item.name)")) { model.change { try model.store.deleteRecipe(item) } }
                            }.frame(minHeight: 50)
                        }
                    }
                }
            }
        }.sheet(item: $editing) { RecipeEditor(recipe: $0).localized() }
    }
    private var deleted: [Recipe] { _ = model.revision; return ((try? model.store.recipes(includeDeleted: true)) ?? []).filter(\.deleted) }
}

struct RecipeEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var recipe: Recipe
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(tr("Name", "שם"), text: $recipe.name).field()
            TextField(tr("Short description", "תיאור קצר"), text: $recipe.details).field()
            TextEditor(text: $recipe.prompt).font(Theme.body).scrollContentBackground(.hidden).padding(6).background(Theme.surface, in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line)).accessibilityLabel(tr("The instruction", "ההוראה"))
            Picker(tr("When to suggest it", "מתי להציע"), selection: $recipe.phase) { ForEach(Recipe.Phase.allCases, id: \.self) { Text($0.label).tag($0) } }.frame(maxWidth: 280)
            HStack { Button(tr("Cancel", "ביטול")) { dismiss() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction); Spacer(); Button(tr("Save", "שמירה")) { model.change { try model.store.save(recipe) }; dismiss() }.buttonStyle(FilledButton()).disabled(recipe.name.isEmpty || recipe.prompt.isEmpty) }
        }.padding(20).frame(width: 520, height: 440).background(Theme.canvas)
    }
}

struct TasksView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var showDone = false
    @State private var owner = ""
    private var owners: [String] { Array(Set(model.tasks.compactMap(\.owner))).sorted() }
    private var shown: [TaskItem] { model.tasks.filter { $0.done == showDone && (owner.isEmpty || $0.owner == owner) } }
    var body: some View {
        Page(title: tr("Tasks", "משימות"), subtitle: tr("Collected from your summaries", "נאספות מהסיכומים")) { EmptyView() } content: {
            HStack { TextField(tr("New task", "משימה חדשה"), text: $text).field().onSubmit(add); Button(tr("Add", "הוספה"), action: add).buttonStyle(FilledButton()).disabled(text.isEmpty) }
            HStack {
                Picker("", selection: $showDone) { Text(tr("Open", "פתוחות")).tag(false); Text(tr("Done", "בוצעו")).tag(true) }.pickerStyle(.segmented).labelsHidden().frame(width: 180)
                if !owners.isEmpty { Picker(tr("Owner", "אחראי"), selection: $owner) { Text(tr("Everyone", "כולם")).tag(""); ForEach(owners, id: \.self) { Text($0).tag($0) } }.frame(width: 200) }
            }
            if shown.isEmpty { StateMessage(symbol: "checklist", title: showDone ? tr("No tasks marked yet", "עוד לא סומנו משימות") : tr("No open tasks", "אין משימות פתוחות"), text: showDone ? tr("Tasks you mark will show up here.", "משימות שסומנו יופיעו כאן.") : tr("Tasks from your next summary will land here on their own.", "משימות מהסיכום הבא ייכנסו לכאן לבד.")) }
            VStack(alignment: .leading, spacing: 0) { ForEach(shown) { TaskRow(task: $0) } }
        }
    }
    private func add() { guard !text.isEmpty else { return }; model.change { try model.store.save(TaskItem(text: text, created: Date())) }; text = "" }
}

struct TaskRow: View {
    @Environment(AppModel.self) private var model
    let task: TaskItem
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button { var changed = task; changed.done.toggle(); model.change { try model.store.save(changed) } } label: { Image(systemName: task.done ? "checkmark.square.fill" : "square").font(.system(size: 17)).foregroundStyle(task.done ? Theme.good : Theme.muted).frame(width: 28, height: 28) }.buttonStyle(.plain).accessibilityLabel(task.done ? tr("Done", "בוצע") : tr("Mark as done", "סימון כבוצע"))
            VStack(alignment: .leading, spacing: 1) {
                BidiText(task.text, color: task.done ? Theme.muted : Theme.ink)
                HStack(spacing: 6) {
                    if let owner = task.owner { Text(owner).font(Theme.small).foregroundStyle(Theme.mine) }
                    if let id = task.noteID, let note = model.note(id) { Button(note.displayTitle) { model.screen = .note(id) }.buttonStyle(.plain).font(Theme.small).foregroundStyle(Theme.accent) }
                }
            }
            IconButton(symbol: "trash", label: tr("Delete task", "מחיקת המשימה")) { model.change { try model.store.deleteTask(task.id) } }
        }.frame(minHeight: 48)
    }
}

struct TrashView: View {
    @Environment(AppModel.self) private var model
    @State private var deleting: Note?
    var body: some View {
        Page(title: tr("Trash", "אשפה"), subtitle: tr("Notes are deleted for good after 30 days", "פתקים נמחקים סופית אחרי 30 יום")) { EmptyView() } content: {
            if model.trash.isEmpty { StateMessage(symbol: "trash", title: tr("Trash is empty", "האשפה ריקה"), text: tr("A note you move here can be restored with its summary and transcript.", "פתק שתעביר לכאן אפשר יהיה לשחזר עם הסיכום והתמלול שלו.")) }
            ForEach(model.trash) { note in
                HStack {
                    VStack(alignment: .leading, spacing: 1) { Text(note.displayTitle).font(.system(size: 14, weight: .medium)); Text(note.deletedAt.map { tr("Moved to Trash on \(Clock.shortDate($0))", "הועבר לאשפה ב-\(Clock.shortDate($0))") } ?? "").font(Theme.small).foregroundStyle(Theme.muted) }
                    Spacer()
                    Button(tr("Restore", "שחזור")) { model.change { try model.store.restore(note.id) } }.buttonStyle(QuietButton())
                    Button(tr("Delete for good", "מחיקה סופית")) { deleting = note }.buttonStyle(QuietButton())
                }.frame(minHeight: 46)
            }
        }.confirmationDialog(tr("Delete \(deleting?.displayTitle ?? "") for good?", "למחוק לתמיד את \(deleting?.displayTitle ?? "")?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button(tr("Delete forever", "מחיקה לתמיד"), role: .destructive) { if let note = deleting { model.change { try model.store.deleteForever(note.id) } } }
        } message: { Text(tr("The note, summary, transcript and pictures will be deleted and can't be restored.", "הפתק, הסיכום, התמלול והתמונות יימחקו ולא יהיה אפשר לשחזר אותם.")) }
    }
}

struct ContextView: View {
    @Environment(AppModel.self) private var model
    @State private var working = false
    @State private var priority = ""
    var body: some View {
        Page(title: tr("My context", "ההקשר שלי"), subtitle: model.context.map { tr("From \($0.noteCount) notes, updated \(Clock.shortDate($0.built))", "לפי \($0.noteCount) פתקים, עודכן ב-\(Clock.shortDate($0.built))") } ?? "") {
            Button(working ? tr("Updating", "מעדכן") : tr("Update", "עדכון")) { working = true; Task { await model.rebuildContext(withModel: true); working = false } }.buttonStyle(FilledButton()).disabled(working)
        } content: {
            if let context = model.context, context.noteCount >= ContextBuilder.minimumNotes {
                if !context.focus.isEmpty { section(tr("What you're working on", "במה אתה עסוק")) { ForEach(context.focus, id: \.self) { BidiText($0) } } }
                section(tr("My priorities", "סדר העדיפויות שלי")) {
                    ForEach(context.priorities, id: \.self) { item in HStack { BidiText(item); IconButton(symbol: "xmark", label: tr("Remove \(item)", "הסרת \(item)")) { save { $0.priorities.removeAll { $0 == item } } } } }
                    HStack { TextField(tr("What matters to you right now", "מה חשוב לך עכשיו"), text: $priority).field().onSubmit(add); Button(tr("Add", "הוספה"), action: add).buttonStyle(QuietButton()).disabled(priority.isEmpty) }
                }
                section(tr("Meetings in the last \(context.activity.count) days", "פגישות ב-\(context.activity.count) הימים האחרונים")) { ActivityChart(days: context.activity) }
                section(tr("People you meet often", "אנשים שאתה פוגש הרבה")) { ForEach(context.contacts.prefix(8)) { person in Button { model.screen = .person(person.email) } label: { HStack { Text(person.name.isEmpty ? person.email : person.name).foregroundStyle(Theme.ink); Spacer(); Text("\(person.notes)").monospacedDigit().foregroundStyle(Theme.muted) }.font(Theme.body).frame(minHeight: 28).contentShape(.rect) }.buttonStyle(.plain) } }
                section(tr("Terms that keep coming up", "מונחים שחוזרים אצלך")) {
                    Text(tr("They help transcription and summaries spell names right.", "הם עוזרים לתמלול ולסיכום לכתוב שמות נכון.")).font(Theme.small).foregroundStyle(Theme.muted)
                    FlowLayout { ForEach(context.terms.prefix(40)) { term in Button { save { $0.terms.removeAll { $0 == term } }; model.change { try model.store.hideTerm(term.text) } } label: { HStack(spacing: 5) { Text(term.text); Image(systemName: "xmark").font(.system(size: 9)) }.font(.system(size: 13)).foregroundStyle(Theme.ink).padding(.horizontal, 10).frame(height: 26).background(Theme.raised, in: .capsule) }.buttonStyle(.plain).accessibilityLabel(tr("Hide \(term.text)", "הסתרת \(term.text)")) } }
                }
            } else { StateMessage(symbol: "person.text.rectangle", title: tr("Not enough meetings yet", "עוד אין מספיק פגישות"), text: tr("After \(ContextBuilder.minimumNotes) meetings, Meetsmith builds a list of terms, people and topics from them. Everything stays on your Mac.", "אחרי \(ContextBuilder.minimumNotes) פגישות Meetsmith יבנה מהן רשימת מונחים, אנשים ונושאים. הכול נשאר במחשב שלך.")) }
        }
    }
    private func add() { let text = priority.trimmingCharacters(in: .whitespaces); guard !text.isEmpty else { return }; save { $0.priorities.append(text) }; priority = "" }
    private func save(_ edit: (inout PersonalContext) -> Void) { guard var context = model.context else { return }; edit(&context); model.change { try model.store.save(context) } }
    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View { VStack(alignment: .leading, spacing: 8) { Text(title).font(Theme.heading).foregroundStyle(Theme.ink); content() } }
}

struct ActivityChart: View {
    let days: [PersonalContext.Day]
    var body: some View {
        let top = max(1, days.map(\.notes).max() ?? 1)
        VStack(spacing: 4) {
            HStack(alignment: .bottom, spacing: 3) { ForEach(days) { day in RoundedRectangle(cornerRadius: 2).fill(day.notes == 0 ? Theme.line : Theme.accent).frame(height: day.notes == 0 ? 3 : 12 + 52 * CGFloat(day.notes) / CGFloat(top)).frame(maxWidth: .infinity).help("\(Clock.shortDate(day.date)): \(day.notes)") } }.frame(height: 66, alignment: .bottom)
            HStack { Text(days.first.map { Clock.shortDate($0.date) } ?? ""); Spacer(); Text(tr("Today", "היום")) }.font(Theme.small).foregroundStyle(Theme.muted)
        }.accessibilityElement(children: .ignore).accessibilityLabel(tr("\(days.reduce(0) { $0 + $1.notes }) meetings in the last \(days.count) days", "\(days.reduce(0) { $0 + $1.notes }) פגישות ב-\(days.count) הימים האחרונים"))
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { let width = proposal.width ?? 400; return CGSize(width: width, height: places(width, subviews).height) }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { for (view, point) in zip(subviews, places(bounds.width, subviews).points) { view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified) } }
    private func places(_ width: CGFloat, _ views: Subviews) -> (points: [CGPoint], height: CGFloat) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, points: [CGPoint] = []
        for view in views { let size = view.sizeThatFits(.unspecified); if x + size.width > width, x > 0 { x = 0; y += row + spacing; row = 0 }; points.append(CGPoint(x: x, y: y)); x += size.width + spacing; row = max(row, size.height) }
        return (points, y + row)
    }
}
