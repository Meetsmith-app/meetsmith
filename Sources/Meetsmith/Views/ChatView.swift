import MeetsmithCore
import SwiftUI
import UniformTypeIdentifiers

/// One-line entry that opens the full conversation.
struct AskBar: View {
    @Environment(AppModel.self) private var model
    let scope: ChatScope, placeholder: String
    @State private var text = ""
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "bubble.right").foregroundStyle(Theme.accent).accessibilityHidden(true)
            TextField(placeholder, text: $text).textFieldStyle(.plain).font(Theme.body).onSubmit(send)
            if !text.isEmpty { Button(tr("Ask", "שאלה"), action: send).buttonStyle(FilledButton()) }
        }.padding(.horizontal, 14).frame(minHeight: 44).background(Theme.surface, in: .rect(cornerRadius: Theme.radius)).overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.line))
    }
    private func send() { guard !text.isEmpty else { return }; model.openChat(scope: scope); model.screen = .chat; model.ask(text); text = "" }
}

struct ChatScreen: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text(title).font(Theme.heading).foregroundStyle(Theme.ink); Spacer(); Button(tr("New question", "שאלה חדשה")) { model.openChat(scope: model.chatScope) }.buttonStyle(QuietButton()).disabled(model.messages.isEmpty) }.padding(.horizontal, 24).padding(.vertical, 14)
            ChatPane()
        }.background(Theme.canvas)
    }
    private var title: String {
        switch model.chatScope {
        case .all: tr("Ask about all meetings", "שאלות על כל הפגישות")
        case .note(let id): tr("Ask about \(model.note(id)?.displayTitle ?? "the meeting")", "שאלות על \(model.note(id)?.displayTitle ?? "הפגישה")")
        case .folder(let id): tr("Ask about the folder \(model.folders.first { $0.id == id }?.name ?? "")", "שאלות על התיקייה \(model.folders.first { $0.id == id }?.name ?? "")")
        case .person(let email): tr("Ask about meetings with \(model.people.first { $0.email == email }?.displayName ?? email)", "שאלות על הפגישות עם \(model.people.first { $0.email == email }?.displayName ?? email)")
        case .company(let domain): tr("Ask about meetings with \(domain)", "שאלות על הפגישות עם \(domain)")
        case .search(let words): tr("Ask about the results for \(words)", "שאלות על התוצאות של \(words)")
        }
    }
}

struct ChatPane: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var recipe: Recipe?
    @State private var files: [ChatAttachment] = []
    @State private var choosing = false
    private var suggestions: [Recipe] { Library.suggested(model.recipes, scope: model.chatScope, isRecording: model.recording != nil) }
    /// Typing "/" lists the recipes whose name matches.
    private var matches: [Recipe] { guard text.hasPrefix("/") else { return [] }; let word = String(text.dropFirst()); return model.recipes.filter { word.isEmpty || $0.name.contains(word) } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if model.messages.isEmpty, model.chatDraft == nil { starter }
                        ForEach(model.messages) { MessageView(message: $0) }
                        if let draft = model.chatDraft { if draft.isEmpty { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(tr("Reading the meetings", "קורא את הפגישות")).font(.system(size: 13)).foregroundStyle(Theme.muted) } } else { AnswerText(text: draft, sources: []) } }
                        if let error = model.chatError { Strip(symbol: "exclamationmark.triangle", text: error, tint: Theme.record, button: tr("Try again", "ניסיון נוסף")) { model.retryChat() } }
                        Color.clear.frame(height: 1).id("end")
                    }.padding(.horizontal, 24).padding(.vertical, 12).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
                }.onChange(of: model.messages.count) { reader.scrollTo("end") }
            }
            composer
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.plainText, .text], allowsMultipleSelection: true) { result in
            for url in (try? result.get()) ?? [] { let open = url.startAccessingSecurityScopedResource(); defer { if open { url.stopAccessingSecurityScopedResource() } }; if let content = try? String(contentsOf: url, encoding: .utf8) { files.append(ChatAttachment(name: url.lastPathComponent, text: String(content.prefix(60_000)))) } }
        }
    }

    private var starter: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Ask anything about what was said. Every answer points to where it was said.", "אפשר לשאול כל דבר על מה שנאמר. כל תשובה מפנה למקום שבו זה נאמר.")).font(Theme.body).foregroundStyle(Theme.muted)
            ForEach(suggestions.prefix(4)) { item in
                Button { model.ask("", recipe: item) } label: { VStack(alignment: .leading, spacing: 2) { Text(item.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink); Text(item.details).font(Theme.small).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 10).background(Theme.surface, in: .rect(cornerRadius: Theme.radius)).overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.line)).contentShape(.rect) }.buttonStyle(.plain)
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !matches.isEmpty { VStack(alignment: .leading, spacing: 0) { ForEach(matches.prefix(6)) { item in Button { recipe = item; text = "" } label: { Text(item.name).font(.system(size: 13)).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading).frame(height: 28).contentShape(.rect) }.buttonStyle(.plain) } } }
            if recipe != nil || !files.isEmpty {
                HStack { if let recipe { chip(recipe.name, "wand.and.sparkles") { self.recipe = nil } }; ForEach(files, id: \.self) { file in chip(file.name, "doc") { files.removeAll { $0 == file } } } }
            }
            HStack(alignment: .bottom, spacing: 6) {
                IconButton(symbol: "paperclip", label: tr("Attach a text file", "צירוף קובץ טקסט")) { choosing = true }
                Menu { ForEach(model.recipes) { item in Button(item.name) { recipe = item } } } label: { Image(systemName: "wand.and.sparkles").frame(width: 30, height: 30) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("Choose a recipe", "בחירת מתכון"))
                TextField(tr("What do you want to know?", "מה לשאול?"), text: $text, axis: .vertical).lineLimit(1...5).textFieldStyle(.plain).font(Theme.body).padding(.vertical, 7).onSubmit(send)
                if model.chatDraft != nil { Button(tr("Stop", "עצירה")) { model.chatTask?.cancel(); model.chatDraft = nil }.buttonStyle(QuietButton()) } else { Button(tr("Send", "שליחה"), action: send).buttonStyle(FilledButton()).disabled(text.isEmpty && recipe == nil) }
            }
        }.padding(10).background(Theme.surface, in: .rect(cornerRadius: Theme.radius)).overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.line)).padding(.horizontal, 24).padding(.bottom, 16).frame(maxWidth: 760).frame(maxWidth: .infinity)
    }
    private func chip(_ text: String, _ symbol: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) { HStack(spacing: 5) { Image(systemName: symbol); Text(text); Image(systemName: "xmark").font(.system(size: 9)) }.font(Theme.small).foregroundStyle(Theme.accent).padding(.horizontal, 9).frame(height: 24).background(Theme.raised, in: .capsule) }.buttonStyle(.plain).accessibilityLabel(tr("Remove \(text)", "הסרת \(text)"))
    }
    private func send() { guard !text.hasPrefix("/"), !text.isEmpty || recipe != nil else { return }; model.ask(text, recipe: recipe, attachments: files); text = ""; recipe = nil; files = [] }
}

struct MessageView: View {
    @Environment(AppModel.self) private var model
    let message: ChatMessage
    var body: some View {
        if message.role == .user {
            VStack(alignment: .leading, spacing: 4) {
                BidiText(message.text, font: .system(size: 15, weight: .semibold))
                if let name = message.recipeName, name != message.text { Text(name).font(Theme.small).foregroundStyle(Theme.accent) }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) { AnswerText(text: message.text, sources: message.sources); IconButton(symbol: "doc.on.doc", label: tr("Copy the answer", "העתקת התשובה")) { model.copyText(message.text, message: tr("Answer copied", "התשובה הועתקה")) } }
        }
    }
}

/// Answer paragraphs followed by the places they rest on.
struct AnswerText: View {
    @Environment(AppModel.self) private var model
    let text: String
    let sources: [ChatSource]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("#") { BidiText(trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), font: .system(size: 15, weight: .semibold)) } else if !trimmed.isEmpty { rich(trimmed) }
            }
            if !sources.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(sources) { source in
                        Button { model.screen = .note(source.noteID) } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Text("\(source.number)").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundStyle(Theme.accent).frame(width: 20, height: 18).background(Theme.raised, in: .rect(cornerRadius: 4))
                                VStack(alignment: .leading, spacing: 1) { Text(source.title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.ink); if !source.excerpt.isEmpty { Text(source.excerpt).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(2) } }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                }.padding(.top, 4)
            }
        }
    }
    private func rich(_ line: String) -> some View {
        let bullet = line.hasPrefix("- ") || line.hasPrefix("* "), words = bullet ? String(line.dropFirst(2)) : line
        let parsed = (try? AttributedString(markdown: words, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(words), latin = HebrewText.direction(words) == .ltr
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            if bullet { Circle().fill(Theme.muted).frame(width: 4, height: 4).offset(y: -4) }
            Text(parsed).font(Theme.body).foregroundStyle(Theme.ink).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }.environment(\.layoutDirection, latin ? .leftToRight : .rightToLeft)
    }
}
