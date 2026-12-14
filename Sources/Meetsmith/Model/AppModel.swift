import AppKit
import MeetsmithCore
import Observation
import UserNotifications

enum Screen: Hashable {
    case home, chat, tasks, people, companies, recipes, templates, connections, context, trash, settings
    case note(String), folder(String), person(String), company(String)
}

/// Everything the app talks to, so that snapshots and tests can run without devices or permissions.
struct Services {
    var store: Store
    var calendar: any CalendarSource
    var speech: any SpeechEngine
    var windows: any WindowReader
    var microphoneUsers: any MicProcessSource
    var secrets: any SecretStore
    /// Set only for demo data; otherwise the engine follows the settings.
    var engine: (any LLMEngine)?
    var captures: @MainActor (AppSettings) -> [any ChannelCapture]
    var cameras: any CameraUseSource = NoCameraUse()

    static func live(store: Store) -> Services {
        let isTestHome = ProcessInfo.processInfo.environment["MEETSMITH_HOME"] != nil
        return Services(store: store, calendar: EventKitSource(), speech: AppleSpeechEngine(), windows: AXWindowReader(), microphoneUsers: SystemAudioProcesses(),
                        secrets: isTestHome ? FileSecretStore(folder: store.home) : KeychainStore(), engine: nil,
                        captures: { [MicCapture(echoCancellation: $0.echoCancellation), SystemTapCapture()] }, cameras: SystemCameras())
    }
}

struct Notice: Identifiable, Equatable { let id = UUID(); var text: String; var isError = false }

@MainActor @Observable final class AppModel {
    let services: Services
    var store: Store { services.store }

    var settings: AppSettings { didSet { if settings != oldValue { settingsChanged(from: oldValue) } } }
    var screen = Screen.home { didSet { if screen != oldValue, !isGoingBack { history.append(oldValue) } } }
    var history: [Screen] = []
    private var isGoingBack = false
    var isSearching = false
    var notice: Notice?

    // Lists shown around the app; reloaded after every change.
    var notes: [Note] = []
    var folders: [Folder] = []
    var templates: [Template] = []
    var recipes: [Recipe] = []
    var tasks: [TaskItem] = []
    var people: [Person] = []
    var companies: [Company] = []
    var chats: [Chat] = []
    var trash: [Note] = []
    var context: PersonalContext?
    /// Grows with every change, so that open screens read their own details again.
    var revision = 0

    var events: [CalendarEvent] = []
    var agenda = Agenda()
    var calendarState = CalendarSyncState.disconnected
    var calendarAccess = CalendarAccess.notAsked
    var calendars: [CalendarInfo] = []
    var briefs: [String: Brief] = [:]
    var isOnline = true

    var recording: LiveRecording?
    var prompt: MeetingPrompt?
    var summaryStates: [String: SummaryState] = [:]
    /// Notes whose PDF document is being written.
    var documentsWriting: Set<String> = []
    var speechInstalled = true
    var dictation = DictationState.idle

    // Chat
    var chatScope = ChatScope.all
    var chatID: String?
    var messages: [ChatMessage] = []
    var chatDraft: String?
    var chatError: String?

    @ObservationIgnored var coordinator = MeetingCoordinator()
    @ObservationIgnored var controller: RecordingController?
    @ObservationIgnored var calendarSync: CalendarSync
    /// Google Calendar read through the user's Claude account. Only when that is switched on in Settings.
    @ObservationIgnored var google: GoogleCalendar?
    var googleEvents: [CalendarEvent] = []
    var googleProblem: String?
    @ObservationIgnored var loops: [Task<Void, Never>] = []
    @ObservationIgnored var pendingSummaries: [String: Task<Void, Never>] = [:]
    @ObservationIgnored var chatTask: Task<Void, Never>?
    @ObservationIgnored var dictationSession: DictationSession?
    @ObservationIgnored var verified: [String: VerifiedMeeting] = [:]
    /// The window read in progress, so that only one runs at a time.
    @ObservationIgnored var windowRead: Task<Void, Never>?
    @ObservationIgnored var slides = SlideKeeper()
    @ObservationIgnored var isStarting = false
    @ObservationIgnored var endedByCall: String?
    /// Window and panel work that lives in AppKit.
    @ObservationIgnored var dockWindow: (Bool) -> Void = { _ in }
    @ObservationIgnored var showWindow: () -> Void = {}
    @ObservationIgnored var settingsApplied: (AppSettings) -> Void = { _ in }
    /// After every look at the events, for the notifications before meetings.
    @ObservationIgnored var eventsRefreshed: ([CalendarEvent]) -> Void = { _ in }

    init(services: Services) {
        self.services = services
        var loaded = services.store.loadSettings()
        if !loaded.didOnboard || L10n.forced != nil { loaded.adopt(language: L10n.language) }
        settings = loaded
        L10n.language = settings.language
        UserDefaults.standard.set(settings.language.code, forKey: "MeetsmithLanguage")
        try? services.store.relabelLibrary()
        calendarSync = CalendarSync(source: services.calendar, store: services.store)
        reload()
    }

    func reload() {
        revision += 1
        attempt {
            notes = try store.notes(); folders = try store.folders(); templates = try store.templates(); recipes = try store.recipes()
            tasks = try store.tasks(); people = try store.people(); companies = try store.companies(); chats = try store.chats()
            trash = try store.trash(); context = try store.personalContext()
        }
    }

    /// Runs a store change and shows the reason if it fails.
    @discardableResult
    func attempt<T>(_ work: () throws -> T) -> T? {
        do { return try work() } catch { notice = Notice(text: error.localizedDescription, isError: true); return nil }
    }
    func change(_ work: () throws -> Void) { if attempt(work) != nil { reload() } }

    func back() {
        guard let last = history.popLast() else { return }
        isGoingBack = true; screen = last; isGoingBack = false
    }

    private func settingsChanged(from old: AppSettings) {
        if old.language != settings.language {
            L10n.language = settings.language
            UserDefaults.standard.set(settings.language.code, forKey: "MeetsmithLanguage")
            attempt { try store.relabelLibrary() }
            reload()
        }
        attempt { try store.save(settings) }
        settingsApplied(settings)
        if old.excludedCalendarIDs != settings.excludedCalendarIDs { Task { await syncCalendar(force: true) } }
        if old.showEventsWithoutGuests != settings.showEventsWithoutGuests { refreshAgenda() }
        if old.googleCalendarViaClaude != settings.googleCalendarViaClaude || old.claudePath != settings.claudePath { google = nil; Task { await syncCalendar(force: true) } }
    }

    func engine(timeout: TimeInterval = 240) throws -> any LLMEngine {
        if let engine = services.engine { return engine }
        switch settings.engine {
        case .claudeCLI:
            guard let path = ClaudeCLIEngine.locate(custom: settings.claudePath) else { throw LLMError.notInstalled }
            return ClaudeCLIEngine(executable: path, timeout: timeout)
        case .anthropicAPI:
            guard let key = services.secrets.read(AnthropicEngine.keyName), !key.isEmpty else { throw LLMError.missingKey }
            return AnthropicEngine(key: key)
        case .geminiCLI:
            guard let path = GeminiCLIEngine.locate(custom: settings.geminiPath) else { throw LLMError.notInstalled }
            return GeminiCLIEngine(executable: path, timeout: timeout)
        case .geminiAPI:
            guard let key = services.secrets.read(GeminiEngine.keyName), !key.isEmpty else { throw LLMError.missingKey }
            return GeminiEngine(key: key)
        case .codexCLI:
            guard let path = CodexCLIEngine.locate(custom: settings.codexPath) else { throw LLMError.notInstalled }
            return CodexCLIEngine(executable: path, timeout: max(timeout, 300))
        case .openAIAPI:
            guard let key = services.secrets.read(OpenAIEngine.keyName), !key.isEmpty else { throw LLMError.missingKey }
            return OpenAIEngine(key: key)
        }
    }

    func note(_ id: String) -> Note? { notes.first { $0.id == id } ?? trash.first { $0.id == id } }

    // MARK: Calendar

    func refreshAgenda(now: Date = Date()) {
        let from = now.addingTimeInterval(-86400), to = now.addingTimeInterval(3 * 86400)
        let system = (try? store.events(from: from, to: to)) ?? []
        events = googleEvents.isEmpty ? system : GoogleCalendar.merge(system, googleEvents, from: from, to: to)
        let next = AgendaPlanner.plan(events: events, now: now, showWithoutGuests: settings.showEventsWithoutGuests)
        if next != agenda { agenda = next }
        for event in next.today.map(\.event) where briefs[event.id] == nil { briefs[event.id] = try? store.brief(eventID: event.id) }
        eventsRefreshed(events)
    }

    /// A tap on a notification before a meeting, or on one of its buttons.
    func openNotification(id: String, action: String) async {
        let eventID = NotificationPlanner.eventID(from: id)
        let event = eventID.flatMap { wanted in events.first { $0.id == wanted } ?? (try? store.event(wanted)) }
        if id.hasPrefix(MeetingNotifier.livePrefix) {
            if action == MeetingNotifier.recordAction || action == UNNotificationDefaultActionIdentifier { await startRecording() } else { screen = .home; showWindow() }
            return
        }
        switch action {
        case MeetingNotifier.joinAction where event != nil: await startRecording(event: event, openLink: true)
        case MeetingNotifier.recordAction where event != nil: await startRecording(event: event)
        default: screen = .home; showWindow()
        }
    }

    func syncCalendar(force: Bool = false) async {
        calendarAccess = await services.calendar.access()
        if calendarAccess == .granted, calendars.isEmpty || force { calendars = await services.calendar.calendars() }
        calendarState = await calendarSync.sync(now: Date(), excluded: settings.excludedCalendarIDs, force: force)
        await refreshGoogle(force: force)
        refreshAgenda()
    }

    /// Reads at most every 15 minutes. Each read is one short `claude` run with the Google Calendar read tool only.
    func refreshGoogle(force: Bool = false) async {
        guard settings.googleCalendarViaClaude else { google = nil; googleEvents = []; googleProblem = nil; return }
        if google == nil {
            guard let path = ClaudeCLIEngine.locate(custom: settings.claudePath) else { googleProblem = LLMError.notInstalled.localizedDescription; return }
            google = GoogleCalendar(connector: ClaudeConnector(executable: path))
        }
        guard let google else { return }
        await google.refresh(now: Date(), force: force)
        googleEvents = await google.current()
        googleProblem = await google.problem
    }

    func connectCalendar() async {
        calendarAccess = await services.calendar.requestAccess()
        await syncCalendar(force: true)
    }

    // MARK: Small note actions

    func update(_ note: Note) { change { try store.save(note) } }
    func moveToTrash(_ note: Note) { change { try store.moveToTrash(note.id) }; if screen == .note(note.id) { screen = .home } }

    func deleteTranscript(_ note: Note) { change { try store.deleteTranscript(noteID: note.id) } }

    func importFiles(_ files: [URL]) {
        var made: [Note] = []
        for file in files {
            attempt { made.append(try store.importTranscript(try TranscriptImporter.read(file), now: Date(), myName: settings.profile.name)) }
        }
        finishImport(made)
    }
    func importText(_ text: String, title: String) {
        if let note = attempt({ try store.importTranscript(try TranscriptImporter.parse(text, title: title.isEmpty ? tr("Imported transcript", "תמלול מיובא") : title), now: Date(), myName: settings.profile.name) }) { finishImport([note]) }
    }
    private func finishImport(_ made: [Note]) {
        guard !made.isEmpty else { return }
        reload()
        notice = Notice(text: made.count == 1 ? tr("Transcript imported. The summary is being written in the background.", "התמלול יובא. הסיכום נכתב ברקע.") : tr("\(made.count) transcripts imported. The summaries are being written in the background.", "\(made.count) תמלולים יובאו. הסיכומים נכתבים ברקע."))
        if let first = made.first { screen = .note(first.id) }
        // One after another, so that many files do not start many requests.
        Task { for note in made { await summarize(noteID: note.id, templateID: settings.defaultTemplateID) } }
    }

    func eraseAllData() {
        guard recording == nil else { notice = Notice(text: tr("Stop the recording first", "קודם צריך לעצור את התיעוד"), isError: true); return }
        loops.forEach { $0.cancel() }
        do {
            for name in EngineChoice.allCases.compactMap(\.keyName) { try services.secrets.write(name, nil) }
            try services.secrets.write("spool-key", nil)
            try store.eraseEverything()
            NSApp.terminate(nil)
        } catch { notice = Notice(text: tr("Delete failed: \(error.localizedDescription)", "המחיקה נכשלה: \(error.localizedDescription)"), isError: true) }
    }
}
