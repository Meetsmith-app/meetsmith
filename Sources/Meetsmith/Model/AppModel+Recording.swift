import AppKit
import MeetsmithCore

struct LiveRecording: Equatable {
    var noteID: String
    var began: Date
    var state = RecordingUpdate.State.starting
    var partial: [Channel: String] = [:]
    var level: [Channel: Double] = [:]
    var problem: [Channel: String] = [:]
    var lastLine = ""
    var offRecord = false
    var micMuted = false
    var silenceWarning = false
    var showConsent = false
    var appBundleID: String?
    var meetingKey: String?
    var eventID: String?
    var eventEnd: Date?
    /// Set while neither channel has carried sound for a while.
    var heardAnything = false
}

extension AppModel {
    /// The one way into recording: the panel, the menu bar, a hot key, a note, or an automatic start.
    func startRecording(note existing: Note? = nil, event: CalendarEvent? = nil, app: MeetingApp? = nil, meeting: VerifiedMeeting? = nil, openLink: Bool = false) async {
        guard Features.allows(.recording) else { notice = Notice(text: Features.unavailableText, isError: true); return }
        guard !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        if recording != nil { await stopRecording(.switchedMeeting) }
        coordinator.dismissPrompt(); prompt = nil
        if openLink, let link = event?.link, let url = URL(string: link.url) { NSWorkspace.shared.open(url) }

        let now = Date()
        let event = event ?? existing?.event ?? EventMatcher.match(meeting, events: events, now: now)
        let key = meeting?.key ?? event?.link.map { "\($0.platform.rawValue):\($0.meetingID.lowercased())" }
        var note = existing ?? ResumeRule.noteToResume(notes: notes, eventID: event?.id, meetingKey: key, now: now)
            ?? Note(title: event?.title ?? "", titleIsAutomatic: event == nil, started: now, event: event, meetingKey: key)
        pendingSummaries[note.id]?.cancel(); pendingSummaries[note.id] = nil
        if note.ended == nil, note.personalNote.isEmpty, attempt({ try store.segments(noteID: note.id) })?.isEmpty == true { note.started = now } // a note opened earlier starts its clock now
        note.ended = nil
        guard attempt({ try store.save(note) }) != nil else { return }

        recording = LiveRecording(noteID: note.id, began: now, showConsent: settings.consentReminder, appBundleID: app?.bundleID ?? coordinator.listeningApps.first?.bundleID, meetingKey: key, eventID: event?.id, eventEnd: event?.end)
        slides = SlideKeeper()
        reload()
        screen = .note(note.id)
        showWindow()
        dockWindow(true)
        if settings.pauseMusic { MusicPauser.pauseIfPlaying() }

        DiagnosticLog.shared.write("recording start: mic permission=\(MicCapture.permission) system audio permission=\(SystemTapCapture.permission.map { "\($0)" } ?? "unknown") echoCancellation=\(settings.echoCancellation) app=\(app?.bundleID ?? "-")")
        do {
            let controller = RecordingController(store: store, engine: services.speech, key: try AudioSpool.key(secrets: services.secrets), sources: services.captures(settings)) { update in
                Task { @MainActor [weak self] in self?.apply(update) }
            }
            self.controller = controller
            let others = event?.others ?? []
            try await controller.start(note: note, setup: .init(locale: settings.transcriptLocale, hints: (try? store.spellingHints(event: event)) ?? [],
                                                                speakerForOthers: others.count == 1 ? others[0].displayName : nil,
                                                                myName: myName, attendees: event?.attendees ?? []), now: now)
            DiagnosticLog.shared.write("speakers: me named=\(!myName.isEmpty) invitees=\(others.count) event=\(event != nil)")
        } catch {
            controller = nil
            DiagnosticLog.shared.write("recording failed to start: \(error.localizedDescription)")
            notice = Notice(text: tr("Recording didn't start: \(error.localizedDescription)", "התיעוד לא התחיל: \(error.localizedDescription)"), isError: true)
            endNote(note.id, summarize: false)
        }
    }

    func stopRecording(_ reason: StopReason = .user) async {
        guard let live = recording, let controller, live.state != .finishing else { return }
        recording?.state = .finishing
        let complete = await controller.stop()
        self.controller = nil
        if !complete { notice = Notice(text: tr("Some of the audio isn't transcribed yet. It's stored encrypted and will be transcribed the next time the app opens.", "חלק מהקול עוד לא תומלל. הוא שמור מוצפן ויתומלל בפתיחה הבאה."), isError: true) } else if reason != .user { notice = Notice(text: reason.label) }
        endedByCall = reason == .callEnded ? live.noteID : nil
        endNote(live.noteID, summarize: reason != .quit)
    }

    private func endNote(_ id: String, summarize: Bool) {
        recording = nil
        dockWindow(false)
        if var note = try? store.note(id) { note.ended = Date(); attempt { try store.save(note) } }
        reload()
        if summarize { scheduleSummary(id) }
    }

    private func apply(_ update: RecordingUpdate) {
        guard recording?.noteID == update.noteID else { return }
        switch update.kind {
        case .state(let state): DiagnosticLog.shared.write("recording state: \(state)")
        case .level(let channel, let level): DiagnosticLog.shared.level(channel, level)
        case .problem(let channel, let text): DiagnosticLog.shared.write("recording problem \(channel.rawValue): \(text ?? "cleared")")
        case .captureFailed(let channel, let reason): DiagnosticLog.shared.write("capture failed \(channel.rawValue): \(reason)")
        case .partial, .segments: break
        }
        switch update.kind {
        case .state(let state):
            guard recording?.state != .finishing else { return }
            if case .failed(let reason) = state { notice = Notice(text: tr("Recording stopped: \(reason)", "התיעוד נעצר: \(reason)"), isError: true); Task { await stopRecording(.failure) }; return }
            if state != .idle { recording?.state = state }
        case .partial(let channel, let text):
            recording?.partial[channel] = text
            if !text.isEmpty { recording?.lastLine = text }
        case .segments:
            if let last = try? store.segments(noteID: update.noteID).last { recording?.lastLine = last.text }
            revision += 1
        case .level(let channel, let level):
            recording?.level[channel] = level
            if level > 0.01, recording?.heardAnything == false { recording?.heardAnything = true }
        case .problem(let channel, let text): recording?.problem[channel] = text
        case .captureFailed(let channel, let reason): recording?.problem[channel] = reason
        }
    }

    func toggleRecording() async { if recording == nil { await startRecording() } else { await stopRecording() } }
    func setOffRecord(_ on: Bool) { recording?.offRecord = on; recording?.partial = [:]; let controller = controller; Task { await controller?.setOffRecord(on) } }
    /// "I am still here" on the silence warning.
    func keepRecording() { recording?.silenceWarning = false; coordinator.userIsPresent(at: Date()) }

    // MARK: Once a second

    func tick(now: Date = Date()) async {
        let microphones = services.microphoneUsers, cameras = services.cameras
        var sample = MeetingSample(now: now)
        (sample.micBundleIDs, sample.cameraOn) = await Task.detached(priority: .utility) { (microphones.activeInputBundleIDs(), cameras.isCameraInUse()) }.value
        sample.frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        sample.events = events; sample.settings = settings
        sample.accessibility = services.windows.isTrusted && settings.verifyWithAccessibility
        // Reading a meeting app's windows can take many seconds (Teams has a large window tree). It runs beside the loop and never holds it up.
        if sample.accessibility, coordinator.listeningApps.isEmpty {
            if !verified.isEmpty { verified = [:] }
        } else if sample.accessibility {
            if windowRead == nil {
                windowRead = Task { [weak self] in
                    let started = Date()
                    await self?.readMeetingWindows()
                    let took = Date().timeIntervalSince(started)
                    if took > 2 { DiagnosticLog.shared.write(String(format: "window read took %.1f s", took)) }
                    self?.windowRead = nil
                }
            }
        } else if !verified.isEmpty { verified = [:] }
        sample.meetings = verified
        if let live = recording, let controller, live.state != .finishing {
            sample.recording = RecordingFacts(eventID: live.eventID, eventEnd: live.eventEnd, meetingKey: live.meetingKey, lastSpeech: await controller.lastSpeech, systemSpeech: await controller.systemSpeech)
            await controller.checkSources()
        }
        let commands = coordinator.tick(sample)
        if prompt != coordinator.prompt { prompt = coordinator.prompt }
        let states = sample.meetings.map { "\($0.key)=\($0.value.state.rawValue)" }.sorted().joined(separator: ",")
        DiagnosticLog.shared.change("tick", "detect mic=[\(sample.micBundleIDs.sorted().joined(separator: ","))] apps=[\(coordinator.listeningApps.map(\.bundleID).joined(separator: ","))] camera=\(sample.cameraOn) ax=\(sample.accessibility) windows=[\(states)] prompt=\(Self.describe(coordinator.prompt)) recording=\(sample.recording != nil)")
        refreshAgenda(now: now)
        for command in commands { await perform(command) }
    }

    /// The name on the user's own sentences: the one in Meetsmith's profile, otherwise the Mac account's full name.
    var myName: String { settings.profile.name.isEmpty ? NSFullUserName() : settings.profile.name }

    static func describe(_ prompt: MeetingPrompt?) -> String {
        switch prompt {
        case .calendar: "calendar"
        case .mic(let app, _): "mic(\(app.bundleID))"
        case .camera(let app, _): "camera(\(app?.bundleID ?? "-"))"
        case .countdown(let app, _, let seconds): "countdown(\(app.bundleID),\(seconds))"
        case nil: "none"
        }
    }

    private func perform(_ command: MeetingCommand) async {
        switch command {
        case .start(let app, let meeting, let event): await startRecording(event: event, app: app, meeting: meeting)
        case .stop(let reason): await stopRecording(reason)
        case .warnSilence: recording?.silenceWarning = true
        case .clearSilenceWarning: recording?.silenceWarning = false
        case .resume(let app): if let note = endedByCall.flatMap({ try? store.note($0) }) { await startRecording(note: note, app: app) }
        }
    }

    /// Window names only, for apps that use the microphone right now.
    private func readMeetingWindows() async {
        var found: [String: VerifiedMeeting] = [:]
        let reader = services.windows
        for app in coordinator.listeningApps.prefix(2) {
            let windows = await withTaskGroup(of: [WindowSnapshot]?.self) { group in
                group.addTask { await reader.windows(bundleID: app.bundleID) }
                group.addTask { try? await Task.sleep(for: .seconds(MeetingVerifier.timeout(for: app))); return nil }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
            if let windows, let meeting = MeetingVerifier.verify(app: app, windows: windows) { found[app.bundleID] = meeting }
            if recording != nil, let windows {
                let marks = MeetingVerifier.speakingLabels(windows)
                DiagnosticLog.shared.change("speaking.\(app.bundleID)", "speaker \(app.bundleID): active=\(found[app.bundleID]?.activeSpeaker ?? "-") state=\(found[app.bundleID]?.state.rawValue ?? "-") labels=\(marks)")
            }
        }
        verified = found
        guard let live = recording, let controller else { return }
        let meeting = live.appBundleID.flatMap { found[$0] } ?? found.values.first
        // "unknown" counts too: Teams does not always show a control Meetsmith reads as joined, and the speaker name is still right.
        guard let meeting, meeting.state != .waiting else { return }
        if live.meetingKey == nil, let key = meeting.key { recording?.meetingKey = key }
        if settings.syncMute, let muted = meeting.isMuted, muted != live.micMuted { recording?.micMuted = muted; await controller.setMicMuted(muted) }
        await controller.setActiveSpeaker(meeting.activeSpeaker, at: Date())
        for link in meeting.links { try? store.addLink(noteID: live.noteID, url: link) }
    }

    func photographMeeting() async {
        guard settings.captureMeetingWindow, let live = recording, !live.offRecord, let bundle = live.appBundleID, let meeting = verified[bundle], meeting.state == .joined,
              let image = await MeetingWindowCamera.shot(meetingBundleID: bundle, meetingTitle: meeting.windowTitle), let print = ImageFingerprint.make(image), slides.shouldKeep(print), let data = MeetingWindowCamera.jpeg(image) else { return }
        attempt { try store.addImage(noteID: live.noteID, at: Date(), data: data) }
        revision += 1
    }

    // MARK: Dictation

    func toggleDictation() async {
        guard Features.allows(.dictation) else { notice = Notice(text: Features.unavailableText, isError: true); return }
        switch dictation {
        case .listening:
            guard let session = dictationSession else { dictation = .idle; return }
            dictation = .writing
            let text = await session.finish()
            dictationSession = nil
            await place(text)
            dictation = .idle
        case .writing: return
        case .idle:
            guard recording == nil else { notice = Notice(text: tr("You can't dictate while a meeting is being recorded", "אי אפשר להכתיב בזמן תיעוד פגישה"), isError: true); return }
            guard let capture = services.captures(settings).first(where: { $0.channel == .me }) else { return }
            let session = DictationSession(capture: capture, engine: services.speech)
            dictationSession = session
            dictation = .listening("")
            do {
                try await session.start(locale: settings.transcriptLocale, hints: (try? store.spellingHints()) ?? []) { text in
                    Task { @MainActor [weak self] in if case .listening? = self?.dictation { self?.dictation = .listening(text) } }
                }
            } catch { dictationSession = nil; dictation = .idle; notice = Notice(text: error.localizedDescription, isError: true) }
        }
    }

    private func place(_ text: String) async {
        guard !text.isEmpty else { return }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        var output = ""
        switch DictationText.prepare(text, vocabulary: (try? store.vocabulary()) ?? [], style: settings.dictationStyles[app] ?? .asSpoken, wakeWord: settings.dictationWakeWord) {
        case .insert(let words): output = words
        case .command(let request):
            do { output = try await DictationText.answer(command: request, engine: engine(), model: settings.model) } catch { notice = Notice(text: error.localizedDescription, isError: true); return }
        }
        if TextInserter.insert(output) == .copied { notice = Notice(text: tr("The text was copied. To type it directly, Meetsmith needs Accessibility permission.", "הטקסט הועתק. כדי להקליד אותו ישירות צריך הרשאת נגישות.")) }
    }
}

enum DictationState: Equatable { case idle, listening(String), writing }
