import Foundation

/// Twenty cancellable seconds between a verified meeting and an automatic start.
public struct AutoStartMachine: Sendable {
    public static let countdown: TimeInterval = 20
    public enum State: Sendable, Equatable { case idle, counting(until: Date, key: String), cancelled(key: String), started(key: String) }
    public private(set) var state = State.idle
    public init() {}

    /// Returns true exactly once, when recording should begin.
    public mutating func tick(meeting: VerifiedMeeting?, appBundleID: String, enabled: Bool, accessibility: Bool, isRecording: Bool, now: Date) -> Bool {
        guard enabled, accessibility, !isRecording, let meeting, meeting.state == .joined else {
            if case .counting = state { state = .idle }
            if meeting == nil { state = .idle }
            return false
        }
        let key = meeting.key ?? appBundleID
        switch state {
        case .counting(let until, key):
            guard now >= until else { return false }
            state = .started(key: key)
            return true
        case .cancelled(key), .started(key): return false
        default:
            state = .counting(until: now.addingTimeInterval(Self.countdown), key: key)
            return false
        }
    }

    public mutating func cancel() { if case .counting(_, let key) = state { state = .cancelled(key: key) } }
    public func secondsLeft(now: Date) -> Int? {
        guard case .counting(let until, _) = state else { return nil }
        return max(0, Int(until.timeIntervalSince(now).rounded(.up)))
    }
}

public enum StopReason: String, Sendable, Codable {
    case user, silence, callEnded, switchedMeeting, failure, quit
    public var label: String {
        switch self {
        case .user: tr("You stopped the recording", "עצרת את התיעוד"); case .silence: tr("Stopped after 10 minutes of silence", "נעצר אחרי 10 דקות של שקט"); case .callEnded: tr("Stopped because the call ended", "נעצר כי השיחה הסתיימה")
        case .switchedMeeting: tr("Stopped because you moved to another meeting", "נעצר כי עברת לפגישה אחרת"); case .failure: tr("Stopped because of an audio problem", "נעצר בגלל תקלה בקול"); case .quit: tr("Stopped because the app quit", "נעצר כי האפליקציה נסגרה")
        }
    }
}

public enum AutoStopAction: Sendable, Equatable { case none, warnSilence, clearWarning, stop(StopReason) }

/// Decides when a recording should end by itself.
public struct AutoStopMachine: Sendable {
    public static let warnAfter: TimeInterval = 7 * 60
    public static let stopAfter: TimeInterval = 10 * 60
    public static let nearEnd: TimeInterval = 5 * 60
    public static let minimumSystemSpeech: TimeInterval = 3 * 60
    /// Leaving a call away from its planned end: long enough for a device change, short enough to feel immediate.
    public static let releaseDelay: TimeInterval = 4
    /// A dropped call that comes back within this time continues in the same note.
    public static let returnGrace: TimeInterval = 60

    private var lastSpeech: Date
    private var warned = false
    private var releasedAt: Date?

    public init(startedAt: Date) { lastSpeech = startedAt }

    public mutating func heardSpeech(at date: Date) { lastSpeech = max(lastSpeech, date) }
    public mutating func callReleased(at date: Date) { releasedAt = date }
    public mutating func callReturned() { releasedAt = nil }

    /// `systemSpeech` is how long the system channel has been transcribed in this note.
    public mutating func tick(now: Date, eventEnd: Date?, systemSpeech: TimeInterval) -> AutoStopAction {
        if let releasedAt, systemSpeech >= Self.minimumSystemSpeech {
            let nearEnd = eventEnd.map { abs(releasedAt.timeIntervalSince($0)) <= Self.nearEnd } ?? false
            if nearEnd || now.timeIntervalSince(releasedAt) >= Self.releaseDelay { return .stop(.callEnded) }
        }
        let silence = now.timeIntervalSince(lastSpeech)
        if silence >= Self.stopAfter { return .stop(.silence) }
        if silence >= Self.warnAfter { if !warned { warned = true; return .warnSilence } } else if warned { warned = false; return .clearWarning }
        return .none
    }
}

public enum ResumeRule {
    public static let window: TimeInterval = 3600
    /// The note to continue when recording starts again: the same meeting, stopped less than an hour ago.
    public static func noteToResume(notes: [Note], eventID: String?, meetingKey: String?, now: Date) -> Note? {
        guard eventID != nil || meetingKey != nil else { return nil }
        return notes.first { note in
            guard canResume(note, now: now) else { return false }
            return (eventID != nil && note.event?.id == eventID) || (meetingKey != nil && note.meetingKey == meetingKey)
        }
    }
    public static func canResume(_ note: Note, now: Date) -> Bool {
        guard note.deletedAt == nil, note.transcriptDeletedAt == nil, let ended = note.ended else { return false }
        return now.timeIntervalSince(ended) <= window
    }
}

