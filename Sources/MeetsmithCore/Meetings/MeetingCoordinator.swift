import Foundation

/// What the floating panel shows. At most one at a time.
public enum MeetingPrompt: Sendable, Equatable {
    case calendar(CalendarPrompt)
    case mic(MeetingApp, CalendarEvent?)
    /// A camera turned on. The app is the meeting app in use or in front, when there is one.
    case camera(MeetingApp?, CalendarEvent?)
    case countdown(MeetingApp, CalendarEvent?, secondsLeft: Int)
}

public enum MeetingCommand: Sendable, Equatable {
    case start(MeetingApp, VerifiedMeeting, CalendarEvent?)
    case stop(StopReason)
    /// The call that just ended came back: continue the same note.
    case resume(MeetingApp)
    case warnSilence, clearSilenceWarning
}

/// One second of the outside world.
public struct MeetingSample: Sendable {
    public var now: Date
    public var micBundleIDs: Set<String> = []
    public var cameraOn = false
    /// The app in front, to name the meeting when only the camera tells that one started.
    public var frontmostBundleID: String?
    public var events: [CalendarEvent] = []
    public var settings = AppSettings()
    public var accessibility = false
    public var meetings: [String: VerifiedMeeting] = [:]
    public var recording: RecordingFacts?
    public init(now: Date) { self.now = now }
}

public struct RecordingFacts: Sendable, Equatable {
    public var eventID: String?
    public var eventEnd: Date?
    public var meetingKey: String?
    public var lastSpeech: Date?
    public var systemSpeech: TimeInterval
    public init(eventID: String? = nil, eventEnd: Date? = nil, meetingKey: String? = nil, lastSpeech: Date? = nil, systemSpeech: TimeInterval = 0) {
        self.eventID = eventID; self.eventEnd = eventEnd; self.meetingKey = meetingKey; self.lastSpeech = lastSpeech; self.systemSpeech = systemSpeech
    }
}

/// Joins the separate rules: calendar prompts, microphone offers, automatic start and automatic stop.
public struct MeetingCoordinator: Sendable {
    public private(set) var prompt: MeetingPrompt?
    private var detector = MicActivityDetector()
    private var camera = CameraActivityDetector()
    private var autoStart = AutoStartMachine()
    private var autoStop: AutoStopMachine?
    private var offer: MeetingApp?
    /// When the offer first reached the screen. An offer held back in a waiting room has not been seen yet, so its time has not started.
    private var offerShownAt: Date?
    /// The meeting app that WebKit's shared audio process listens for (new Teams and other apps built on WebKit), while it listens.
    private var webKitOwner: String?
    private var dismissed: Set<String> = []
    private var lastReleased: MeetingApp?
    private var left: (app: MeetingApp?, at: Date)?

    public init() {}
    public var listeningApps: [MeetingApp] { detector.listeningApps.sorted { ($0.isBrowser ? 1 : 0, $0.bundleID) < ($1.isBrowser ? 1 : 0, $1.bundleID) } }

    public mutating func tick(_ sample: MeetingSample) -> [MeetingCommand] {
        var commands: [MeetingCommand] = []
        let now = sample.now, settings = sample.settings
        if sample.recording == nil { autoStop = nil } else if autoStop == nil { autoStop = AutoStopMachine(startedAt: now) }

        let listening = listeners(sample)
        for event in detector.tick(bundleIDs: listening, now: now, muted: settings.mutedBundleIDs, enabled: settings.micPrompts, isRecording: sample.recording != nil) {
            switch event {
            case .suggest(let app): offer = app; offerShownAt = nil
            // The offer keeps its own time below, so that one held back in a waiting room still shows once the call begins.
            case .hideSuggestion(let app): if offer == app, !detector.isListening(app.bundleID) { offer = nil }
            case .released(let app):
                if offer == app { offer = nil }
                if sample.recording != nil { lastReleased = app }
                if detector.listeningApps.isEmpty { autoStop?.callReleased(at: now) } // another meeting app may still be in the call
            case .returned: autoStop?.callReturned()
            }
        }

        let covered = sample.recording != nil || offer != nil || autoStart.secondsLeft(now: now) != nil
        camera.tick(cameraOn: sample.cameraOn, now: now, enabled: settings.cameraPrompts, covered: covered)

        let verified = listeningApps.compactMap { app in sample.meetings[app.bundleID].map { (app, $0) } }
        let joined = verified.first { $0.1.state == .joined }

        if let facts = sample.recording {
            offer = nil; offerShownAt = nil
            if let id = facts.eventID { dismissed.formUnion(sample.events.filter { $0.id == id }.map(Self.promptID)) }
            if settings.switchMeetings, let key = facts.meetingKey, let (app, meeting) = joined, let other = meeting.key, other != key {
                prompt = nil
                return [.stop(.switchedMeeting), .start(app, meeting, EventMatcher.match(meeting, events: sample.events, now: now))]
            }
            if let heard = facts.lastSpeech { autoStop?.heardSpeech(at: heard) }
            if settings.autoStop, let action = autoStop?.tick(now: now, eventEnd: facts.eventEnd, systemSpeech: facts.systemSpeech) {
                switch action {
                case .none: break
                case .warnSilence: commands.append(.warnSilence)
                case .clearWarning: commands.append(.clearSilenceWarning)
                case .stop(let reason):
                    commands.append(.stop(reason))
                    if reason == .callEnded { left = (lastReleased, now) }
                }
            }
        }
        if let gone = left, sample.recording == nil {
            if now.timeIntervalSince(gone.at) > AutoStopMachine.returnGrace { left = nil } else if let app = gone.app, detector.isListening(app.bundleID) {
                left = nil; offer = nil; prompt = nil
                return [.resume(app)]
            }
        }
        if let (app, meeting) = joined ?? verified.first {
            if autoStart.tick(meeting: meeting, appBundleID: app.bundleID, enabled: settings.autoStart, accessibility: sample.accessibility, isRecording: sample.recording != nil, now: now) {
                commands.append(.start(app, meeting, EventMatcher.match(meeting, events: sample.events, now: now)))
                offer = nil
            }
        } else { _ = autoStart.tick(meeting: nil, appBundleID: "", enabled: false, accessibility: false, isRecording: sample.recording != nil, now: now) }

        prompt = choosePrompt(sample, joined: joined)
        return commands
    }

    /// Bundle ids that listen now. WebKit's audio process stands for the meeting app in front when it began, not always for Safari.
    private mutating func listeners(_ sample: MeetingSample) -> Set<String> {
        var ids = sample.micBundleIDs
        guard ids.contains(MeetingApps.webKitAudio) else { webKitOwner = nil; return ids }
        if webKitOwner == nil, let front = sample.frontmostBundleID, let app = MeetingApps.app(forProcess: front), !app.isBrowser { webKitOwner = app.bundleID }
        if let owner = webKitOwner { ids.remove(MeetingApps.webKitAudio); ids.insert(owner) }
        return ids
    }

    private mutating func choosePrompt(_ sample: MeetingSample, joined: (MeetingApp, VerifiedMeeting)?) -> MeetingPrompt? {
        if let seconds = autoStart.secondsLeft(now: sample.now), let (app, meeting) = joined {
            return .countdown(app, EventMatcher.match(meeting, events: sample.events, now: sample.now), secondsLeft: seconds)
        }
        let plan = PromptScheduler.plan(events: sample.events, now: sample.now, enabled: sample.settings.calendarPrompts, recordingEventID: sample.recording?.eventID, dismissed: dismissed)
        if let due = PromptScheduler.due(plan, now: sample.now).last { return .calendar(due) }
        // Shown in a waiting room too, as other meeting notepads do: only the automatic start waits until the call is joined.
        if let app = offer {
            let shown = offerShownAt ?? sample.now
            offerShownAt = shown
            if sample.now.timeIntervalSince(shown) < MicActivityDetector.suggestionLifetime {
                return .mic(app, EventMatcher.match(sample.meetings[app.bundleID], events: sample.events, now: sample.now))
            }
            offer = nil; offerShownAt = nil
        }
        guard sample.recording == nil, camera.isSuggesting else { return nil }
        let app = listeningApps.first ?? sample.frontmostBundleID.flatMap { MeetingApps.app(forProcess: $0) }
        return .camera(app, EventMatcher.byTime(events: sample.events, now: sample.now))
    }

    /// The user closed the panel, chose an action on it, or cancelled the countdown.
    public mutating func dismissPrompt() {
        switch prompt {
        case .calendar(let item): dismissed.insert(item.id)
        case .mic: offer = nil; offerShownAt = nil
        case .camera: camera.dismiss()
        case .countdown: autoStart.cancel()
        case nil: break
        }
        prompt = nil
    }
    /// "Keep recording" on the silence warning counts as hearing somebody.
    public mutating func userIsPresent(at date: Date) { autoStop?.heardSpeech(at: date) }
    private static func promptID(_ event: CalendarEvent) -> String { "\(event.id)@\(event.start.timeIntervalSince1970)" }
}
