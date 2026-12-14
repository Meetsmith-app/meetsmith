import AppKit
import MeetsmithCore

/// Invented people and meetings, for snapshots and the self test. Never mixed with the user's data.
enum Demo {
    struct Quiet: CalendarSource {
        var state: CalendarAccess = .granted
        func access() async -> CalendarAccess { state }
        func requestAccess() async -> CalendarAccess { state }
        func calendars() async -> [CalendarInfo] { [CalendarInfo(id: "work", name: "Work", account: "noah@gale-studio.example"), CalendarInfo(id: "home", name: "Family", account: "iCloud")] }
        func events(from: Date, to: Date, refresh: Bool) async throws -> [CalendarEvent] { Demo.events(now: Date()) }
    }
    struct NoWindows: WindowReader { var isTrusted: Bool { false }; func windows(bundleID: String) async -> [WindowSnapshot] { [] } }
    struct NoMicrophones: MicProcessSource { func activeInputBundleIDs() -> Set<String> { [] } }

    static func temporaryHome() -> URL { FileManager.default.temporaryDirectory.appending(path: "meetsmith-demo-\(UUID().uuidString)", directoryHint: .isDirectory) }

    @MainActor static func services(_ store: Store, access: CalendarAccess = .granted, speech: any SpeechEngine = AppleSpeechEngine(), captures: @escaping @MainActor (AppSettings) -> [any ChannelCapture] = { _ in [] }) -> Services {
        Services(store: store, calendar: Quiet(state: access), speech: speech, windows: NoWindows(), microphoneUsers: NoMicrophones(), secrets: FileSecretStore(folder: store.home), engine: engine, captures: captures)
    }

    static let me = Attendee(name: "Noah Baker", email: "noah@gale-studio.example", response: .accepted, isSelf: true, isOrganizer: true)
    static let dana = Attendee(name: "Dana Levy", email: "dana@orchid.example", response: .accepted)
    static let amir = Attendee(name: "Amir Cohen", email: "amir@orchid.example", response: .tentative)
    static let sarah = Attendee(name: "Sarah Miller", email: "sarah@northwind.example", response: .accepted)

    static func events(now: Date) -> [CalendarEvent] {
        let minute = 60.0
        return [
            CalendarEvent(id: "now", calendarID: "work", calendarName: "Work", title: "Weekly status with Orchid", start: now.addingTimeInterval(-4 * minute), end: now.addingTimeInterval(41 * minute), attendees: [me, dana, amir], conferenceURL: "https://us02web.zoom.us/j/83122334455", seriesID: "weekly"),
            CalendarEvent(id: "next", calendarID: "work", calendarName: "Work", title: "Design review: onboarding", start: now.addingTimeInterval(75 * minute), end: now.addingTimeInterval(105 * minute), attendees: [me, sarah], conferenceURL: "https://meet.google.com/abc-defg-hij"),
            CalendarEvent(id: "tomorrow", calendarID: "work", calendarName: "Work", title: "Quarterly planning", start: now.addingTimeInterval(1500 * minute), end: now.addingTimeInterval(1560 * minute), attendees: [me, dana]),
        ]
    }

    static let lines: [(Channel, String)] = [
        (.others, "Good morning. We wanted to go over the site launch and next quarter's budget"),
        (.me, "Great. On our side the design is final, only the checkout screen fixes are left"),
        (.others, "When will you finish them? We want to go live on January 12"),
        (.me, "We'll finish by Thursday, and I'll send you a build to review"),
        (.others, "Good. As for the budget, we got $45,000 approved for the quarter, including maintenance"),
        (.me, "That works. I only need final sign-off on the copy"),
        (.others, "I'll send over the copy by tomorrow at noon"),
    ]

    static func seed(_ store: Store, now: Date = Date()) throws {
        var settings = AppSettings()
        settings.didOnboard = true; settings.profile.name = "Noah Baker"; settings.profile.role = "Project manager"; settings.profile.company = "Gale Studio"
        settings.retentionActivatedAt = now
        try store.save(settings)
        let past = CalendarEvent(id: "past", calendarID: "work", calendarName: "Work", title: "Orchid site launch", start: now.addingTimeInterval(-7200), end: now.addingTimeInterval(-4500), attendees: [me, dana, amir], seriesID: "weekly")
        let main = Note(id: "main", title: past.title, titleIsAutomatic: false, started: past.start, ended: past.end, event: past, personalNote: "# Remember\n- Ask about the copy\n- [ ] Check the checkout screen\n- [x] Approve the colors\n\nThe launch page copy is still a draft.\nLink: https://example.com/launch")
        try store.save(main)
        let segments = lines.enumerated().map { index, line in Segment(id: "s\(index)", noteID: "main", channel: line.0, speaker: line.0 == .others ? "Dana Levy" : nil, start: Double(index) * 14 + 5, end: Double(index) * 14 + 16, text: line.1) }
        try store.add(segments)
        try store.save(Summary(id: "sum", noteID: "main", templateID: "builtin.general", templateName: Library.templates.first?.name ?? "General", sections: [
            SummarySection(heading: "Site launch", lines: [SummaryLine(id: "l1", text: "The design is final. Fixes to the checkout screen remain, and they'll be done by Thursday.", sources: ["s1", "s3"]), SummaryLine(id: "l2", text: "Going live is planned for January 12.", sources: ["s2"])]),
            SummarySection(heading: "Budget", lines: [SummaryLine(id: "l3", text: "A $45,000 budget was approved for the quarter, including maintenance.", sources: ["s4"])]),
        ], actions: [ActionItem(id: "a1", action: "Send a build for review", owner: "Noah", detail: "By Thursday", sources: ["s3"]), ActionItem(id: "a2", action: "Send the final copy", owner: "Dana", detail: "By tomorrow at noon", sources: ["s6"])], created: now))
        if let summary = try store.summaries(noteID: "main").first { try store.importTasks(from: summary) }
        let others: [(String, String, Double, [Attendee])] = [("review", "Design review: onboarding", 26, [me, sarah]), ("budget", "Maintenance budget", 50, [me, dana]), ("hiring", "Interview for the design role", 75, [me]), ("kickoff", "Orchid project kickoff", 240, [me, dana, amir])]
        for (id, title, hours, people) in others {
            let start = now.addingTimeInterval(-hours * 3600), event = CalendarEvent(id: "e-\(id)", calendarID: "work", calendarName: "Work", title: title, start: start, end: start.addingTimeInterval(1800), attendees: people)
            try store.save(Note(id: id, title: title, titleIsAutomatic: false, started: start, ended: start.addingTimeInterval(1800), event: event, keepForever: id == "kickoff"))
            try store.add([Segment(noteID: id, channel: .others, start: 3, end: 9, text: id == "review" ? "The onboarding flow needs a shorter first screen and a clear progress bar" : "We talked about \(title) and Orchid's checkout screen")])
        }
        try store.deleteTranscript(noteID: "budget", now: now)
        try store.save(Note(id: "trashed", title: "Old note", started: now.addingTimeInterval(-900_000), ended: now.addingTimeInterval(-899_000))); try store.moveToTrash("trashed", now: now)
        let folder = Folder(id: "orchid", name: "Orchid", symbol: "briefcase", details: "Building and maintaining the site", favorite: true)
        try store.save(folder); try store.save(Folder(id: "site", name: "Site", parentID: "orchid")); try store.save(Folder(id: "hiring", name: "Hiring", symbol: "person.2"))
        for id in ["main", "budget", "kickoff"] { try store.addNote(id, toFolder: "orchid") }
        try store.save(FolderRule(folderID: "orchid", kind: .series, value: "weekly", label: "Weekly status with Orchid"))
        try store.save(Store.VocabularyEntry(term: "Orchid")); try store.save(Store.VocabularyEntry(term: "my signature", replacement: "Best, Noah Baker, Gale Studio"))
        try store.save(Automation(name: "Orchid to folder", filter: .company("orchid.example"), action: .addToFolder("orchid")))
        try store.replaceEvents(events(now: now), from: now.addingTimeInterval(-86400), to: now.addingTimeInterval(3 * 86400))
        var context = try ContextBuilder.build(store: store, now: now)
        context.focus = ["Orchid site launch on January 12", "Closing the maintenance budget"]; context.priorities = ["Finish the checkout screen"]
        try store.save(context)
    }

    /// Answers in the same shape a model would, without a network.
    static let engine = FakeEngine { request in
        request.system.contains("\"sections\"")
            ? #"{"title":"Site launch","sections":[{"heading":"Launch","lines":[{"text":"Going live on January 12.","sources":[3]}]}],"actions":[]}"#
            : "Going live is planned for January 12 [1]."
    }
}
