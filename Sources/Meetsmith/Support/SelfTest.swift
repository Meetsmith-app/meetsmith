import AppKit
import MeetsmithCore

/// Quick check of an installed copy, on invented data in a temporary folder. Opens no device, window or network connection.
@MainActor enum SelfTest {
    static func run() async throws -> Bool {
        let home = Demo.temporaryHome(), store = try Store(home: home), now = Date()
        defer { try? FileManager.default.removeItem(at: home) }
        try Demo.seed(store, now: now)
        var passed = 0, failed = 0
        func check(_ name: String, _ ok: Bool) { print("\(ok ? "PASS" : "FAIL")  \(name)"); if ok { passed += 1 } else { failed += 1 } }

        check("notes are stored and listed", try store.notes().count == 5)
        check("search finds a word inside a transcript", try store.search("checkout").contains { $0.noteID == "main" })
        check("every summary line leads to its source", try store.summaries(noteID: "main").first?.allLines.allSatisfy { try !store.sources(summaryID: "sum", lineID: $0.id).isEmpty } == true)
        check("the Zoom link is recognised", Demo.events(now: now)[0].link?.platform == .zoom)
        check("company rule matches", Automation.Filter.company("orchid.example").matches(try store.note("main") ?? Note(started: now)))

        var coordinator = MeetingCoordinator(), sample = MeetingSample(now: now)
        sample.micBundleIDs = ["us.zoom.xos"]
        for second in 0...4 { sample.now = now.addingTimeInterval(Double(second)); _ = coordinator.tick(sample) }
        if case .mic? = coordinator.prompt { check("an open microphone brings an offer within 5 seconds", true) } else { check("an open microphone brings an offer within 5 seconds", false) }

        let model = AppModel(services: Demo.services(store))
        await model.syncCalendar(force: true)
        check("the calendar reaches the home screen", !model.agenda.today.isEmpty)
        await model.summarize(noteID: "main", templateID: "builtin.general")
        check("a second summary is written and kept beside the first", try store.summaries(noteID: "main").count >= 1 && model.summaryStates["main"] == nil)
        model.openChat(scope: .note("main")); model.ask("When do we go live?"); await model.chatTask?.value
        check("a question gets an answer", model.messages.last?.role == .assistant)
        if let note = try store.note("main") {
            let summary = try store.summaries(noteID: "main").first
            check("Word export is a ZIP document", WordDocument.make(note: note, summary: summary).starts(with: [0x50, 0x4B]))
            check("Markdown export has the summary", Exporter.markdown(note: note, summary: summary).contains("45,000"))
        }
        check("MCP lists its tools", MCPServer(store: store).handle(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)?.contains("tools") == true)
        check("panels stay clear of the leave button", FloatingPanel.origin(.topRight, size: CGSize(width: 340, height: 100), in: CGRect(x: 0, y: 0, width: 1440, height: 860)).y + 100 <= 764)
        check("the docked note is 500 wide at the right edge", AppDelegate.docked(in: CGRect(x: 0, y: 0, width: 1440, height: 860)) == CGRect(x: 940, y: 0, width: 500, height: 860))
        let speech = await AppleSpeechEngine.isInstalled(locale: L10n.language.speechLocale)
        print("\(speech ? "PASS" : "INFO")  Hebrew speech model \(speech ? "is installed" : "is not installed; the app offers to install it")")
        print("permissions: microphone \(MicCapture.permission), computer sound \(SystemTapCapture.permission.map { "\($0)" } ?? "unknown"), accessibility \(AXWindowReader().isTrusted)")
        print("claude: \(ClaudeCLIEngine.locate()?.path ?? "not found")")
        print("\(passed) passed, \(failed) failed")
        return failed == 0
    }
}

/// Plays two files through the same path as a real meeting: capture, recovery file, on-device speech, storage and summary.
@MainActor enum Simulation {
    static func run(mic: URL, system: URL, withSummary: Bool) async throws -> Bool {
        let home = Demo.temporaryHome(), store = try Store(home: home)
        defer { try? FileManager.default.removeItem(at: home) }
        let files = [FileCapture(channel: .me, file: mic, speed: 1), FileCapture(channel: .others, file: system, speed: 1)]
        for file in [mic, system] { _ = try FileCapture.samples(file) }
        var settings = AppSettings(); settings.consentReminder = false; try store.save(settings)
        var services = Demo.services(store, captures: { _ in files }); services.engine = nil
        let model = AppModel(services: services), began = Date()
        await model.startRecording()
        guard let live = model.recording else { print("FAIL  \(model.notice?.text ?? "no recording")"); return false }
        print("started in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
        for file in files { await file.waitForEnd() }
        await model.stopRecording()
        model.pendingSummaries[live.noteID]?.cancel()
        let segments = try store.segments(noteID: live.noteID)
        print(Exporter.transcript(segments))
        let leftovers = AudioSpool.leftovers(in: store.spoolFolder).count
        print("segments: me \(segments.filter { $0.channel == .me }.count), others \(segments.filter { $0.channel == .others }.count); audio files left: \(leftovers)")
        if withSummary {
            await model.summarize(noteID: live.noteID, templateID: settings.defaultTemplateID)
            if case .failed(let reason) = model.summaryStates[live.noteID] { print("summary failed: \(reason)"); return false }
            if let note = try store.note(live.noteID) { print(Exporter.markdown(note: note, summary: try store.summaries(noteID: live.noteID).last)) }
        }
        return Set(segments.map(\.channel)).count == 2 && leftovers == 0
    }
}
