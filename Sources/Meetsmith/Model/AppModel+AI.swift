import AppKit
import MeetsmithCore

enum SummaryState: Equatable { case waiting, writing([String]), failed(String) }

extension AppModel {
    /// Ten quiet seconds after the end; starting again cancels it.
    func scheduleSummary(_ noteID: String) {
        pendingSummaries[noteID]?.cancel()
        summaryStates[noteID] = .waiting
        pendingSummaries[noteID] = Task {
            try? await Task.sleep(for: .seconds(SummaryPolicy.delay))
            guard !Task.isCancelled else { summaryStates[noteID] = nil; return }
            pendingSummaries[noteID] = nil
            let segments = (try? store.segments(noteID: noteID)) ?? [], existing = (try? store.summaries(noteID: noteID).count) ?? 0
            let duration = (segments.map(\.end).max() ?? 0) - (segments.map(\.start).min() ?? 0)
            if SummaryPolicy.shouldSummarize(segments: segments, duration: duration, existing: existing) { await summarize(noteID: noteID, templateID: settings.defaultTemplateID) } else {
                summaryStates[noteID] = nil
                await afterMeeting(noteID)
            }
        }
    }

    func summarize(noteID: String, templateID: String) async {
        guard Features.allows(.summaries) else { notice = Notice(text: Features.unavailableText, isError: true); return }
        guard let note = try? store.note(noteID), let template = templates.first(where: { $0.id == templateID }) ?? templates.first else { return }
        if case .writing = summaryStates[noteID] { return }
        summaryStates[noteID] = .writing([])
        do {
            let input = SummaryInput(note: note, segments: try store.segments(noteID: noteID), template: template, vocabulary: try store.spellingHints(event: note.event),
                                     profile: settings.profile, language: settings.summaryLanguage.promptName, model: settings.model)
            let result = try await Summarizer(engine: engine()).summarize(input, now: Date()) { partial in
                let lines = Summarizer.preview(partial)
                Task { @MainActor [weak self] in if case .writing? = self?.summaryStates[noteID] { self?.summaryStates[noteID] = .writing(lines) } }
            }
            try store.save(result.summary)
            try store.importTasks(from: result.summary)
            // The note may have been edited while the summary was written, so read it again.
            if var fresh = try store.note(noteID), fresh.titleIsAutomatic, !result.title.isEmpty { fresh.title = result.title; try store.save(fresh) }
            summaryStates[noteID] = nil
            reload()
            await afterMeeting(noteID)
        } catch LLMError.rateLimited {
            // The AI plan's own limit. It resets by itself, so the summary is tried again later without asking.
            summaryStates[noteID] = .failed(SummaryPolicy.rateLimitedText)
            reload()
            pendingSummaries[noteID] = Task {
                try? await Task.sleep(for: .seconds(SummaryPolicy.rateLimitRetry))
                guard !Task.isCancelled, case .failed? = summaryStates[noteID] else { return }
                pendingSummaries[noteID] = nil
                await summarize(noteID: noteID, templateID: templateID)
            }
        } catch {
            summaryStates[noteID] = .failed(error.localizedDescription)
            reload()
        }
    }

    /// Rules and the Markdown folder. A failure is shown and never touches the summary.
    func afterMeeting(_ noteID: String) async {
        let failed = await AutomationRunner(store: store).run(noteID: noteID, now: Date()).compactMap(\.error)
        if let reason = failed.first { notice = Notice(text: tr("Automation rule failed: \(reason)", "כלל אוטומטי נכשל: \(reason)"), isError: true) }
        syncMarkdown(noteID)
        reload()
    }

    func syncMarkdown(_ noteID: String) {
        guard let folder = settings.markdownFolder, let note = try? store.note(noteID) else { return }
        attempt { try MarkdownFolder.write(note: note, summary: store.summaries(noteID: noteID).last, to: URL(fileURLWithPath: folder, isDirectory: true)) }
    }

    func retryAutomations(noteID: String) async {
        for run in (try? store.runs(noteID: noteID)) ?? [] where run.error != nil { try? store.clearRun(run.automationID, note: noteID) }
        await afterMeeting(noteID)
    }

    // MARK: Brief

    func makeBrief(_ event: CalendarEvent) async {
        if briefs[event.id]?.state == .writing { return }
        let engine = try? engine(), previous = briefs[event.id]
        briefs[event.id] = Brief.writing(event.id, openItems: previous?.openItems ?? [])
        do {
            briefs[event.id] = try await BriefService(store: store, engine: engine).make(for: event, model: settings.model, now: Date()) { text in
                Task { @MainActor [weak self] in if self?.briefs[event.id]?.state == .writing { self?.briefs[event.id]?.text = text } }
            }
        } catch { briefs[event.id] = previous; notice = Notice(text: error.localizedDescription, isError: true) }
    }

    /// Shortly before a meeting with people we met before.
    func prepareBriefs(now: Date = Date()) async {
        guard settings.automaticBriefs else { return }
        for event in events where event.start > now && event.start.timeIntervalSince(now) < 600 && !event.others.isEmpty && !event.isDeclined && briefs[event.id] == nil {
            if (try? store.earlierNotes(relatedTo: event).isEmpty) == false { await makeBrief(event) }
        }
    }

    // MARK: Chat

    func openChat(scope: ChatScope) { chatTask?.cancel(); chatScope = scope; chatID = nil; messages = []; chatDraft = nil; chatError = nil }
    func open(_ chat: Chat) { openChat(scope: chat.scope); chatID = chat.id; messages = (try? store.messages(chatID: chat.id)) ?? []; screen = .chat }

    func ask(_ question: String, recipe: Recipe? = nil, attachments: [ChatAttachment] = []) {
        guard Features.allows(.chat) else { notice = Notice(text: Features.unavailableText, isError: true); return }
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard chatDraft == nil, !text.isEmpty || recipe != nil else { return }
        let shown = text.isEmpty ? recipe?.name ?? "" : text, scope = chatScope, history = messages
        let chat = chats.first { $0.id == chatID } ?? Chat(title: String(shown.prefix(60)), scope: scope, updated: Date())
        let question = ChatMessage(chatID: chat.id, role: .user, text: shown, recipeName: recipe?.name, created: Date())
        guard attempt({ () throws -> Void in var saved = chat; saved.updated = Date(); try store.save(saved); try store.save(question) }) != nil else { return }
        chatID = chat.id; messages.append(question); chatDraft = ""; chatError = nil
        chats = (try? store.chats()) ?? chats
        chatTask = Task {
            do {
                let answer = try await ChatService(store: store, engine: engine()).ask(shown, scope: scope, history: history, recipe: recipe, attachments: attachments, model: settings.model) { partial in
                    Task { @MainActor [weak self] in if self?.chatID == chat.id, self?.chatDraft != nil { self?.chatDraft = partial } }
                }
                let reply = ChatMessage(chatID: chat.id, role: .assistant, text: answer.text, sources: answer.sources, created: Date())
                try store.save(reply)
                if chatID == chat.id { messages.append(reply); chatDraft = nil }
            } catch { if chatID == chat.id { chatDraft = nil; if !Task.isCancelled { chatError = error.localizedDescription } } }
        }
    }
    func retryChat() { if let last = messages.last, last.role == .user { messages.removeLast(); ask(last.text, recipe: recipes.first { $0.name == last.recipeName }) } }

    func checkEngine() async {
        do { _ = try await engine().complete(LLMRequest(system: tr("Answer in one word.", "ענה במילה אחת."), prompt: tr("Is the connection working? Answer: yes", "האם החיבור עובד? ענה: כן"), model: settings.model, maxTokens: 50)); notice = Notice(text: tr("The connection to the AI works", "החיבור ל-Claude עובד")) } catch { notice = Notice(text: error.localizedDescription, isError: true) }
    }

    // MARK: Follow-up mail

    func followUp(note: Note, summary: Summary) async -> FollowUpDraft {
        let basic = FollowUpWriter.basic(note: note, summary: summary, profile: settings.profile)
        do { return try await FollowUpWriter.write(note: note, summary: summary, profile: settings.profile, samples: settings.writingSamples, engine: engine(), model: settings.model) } catch {
            notice = Notice(text: tr("\(error.localizedDescription) A draft based on the summary is ready in the meantime.", "\(error.localizedDescription) בינתיים הוכנה טיוטה לפי הסיכום."), isError: true)
            return basic
        }
    }

    // MARK: My context

    func rebuildContext(withModel: Bool) async {
        let store = store, old = context
        do {
            var built = try await Task.detached(priority: .utility) { try ContextBuilder.build(store: store, now: Date()) }.value
            built.focus = old?.focus ?? []; built.priorities = old?.priorities ?? []
            if withModel { built = try await ContextBuilder.addFocus(to: built, store: store, engine: engine(), model: settings.model) }
            try store.save(built)
            context = built
        } catch { notice = Notice(text: error.localizedDescription, isError: true) }
    }
}

// MARK: Copying and saving

extension AppModel {
    func copySummary(_ note: Note, _ summary: Summary?) {
        let board = NSPasteboard.general, html = Exporter.html(note: note, summary: summary)
        board.clearContents()
        board.setString(html, forType: .html)
        if let rich = try? NSAttributedString(data: Data(html.utf8), options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil),
           let rtf = try? rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) { board.setData(rtf, forType: .rtf) }
        board.setString(Exporter.plainText(note: note, summary: summary), forType: .string)
        notice = Notice(text: tr("Summary copied", "הסיכום הועתק"))
    }
    func copyText(_ text: String, message: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); notice = Notice(text: message) }

    func save(_ data: Data, name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if attempt({ try data.write(to: url, options: .atomic) }) != nil { notice = Notice(text: tr("File saved", "הקובץ נשמר")) }
    }
}
