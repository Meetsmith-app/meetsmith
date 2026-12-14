import Foundation

/// What Accessibility says about one window: no pixels, only names.
public struct WindowSnapshot: Sendable, Equatable {
    public var title: String
    public var url: String
    public var labels: [String]
    public init(title: String, url: String = "", labels: [String] = []) { self.title = title; self.url = url; self.labels = labels }
}

public protocol WindowReader: Sendable {
    var isTrusted: Bool { get }
    func windows(bundleID: String) async -> [WindowSnapshot]
}

public struct VerifiedMeeting: Sendable, Equatable {
    public enum JoinState: String, Sendable { case waiting, joined, unknown }
    public var platform: Platform?
    public var meetingID: String?
    public var state: JoinState
    public var isMuted: Bool?
    public var windowTitle: String
    public var activeSpeaker: String?
    public var links: [String]
    public init(platform: Platform? = nil, meetingID: String? = nil, state: JoinState, isMuted: Bool? = nil, windowTitle: String = "", activeSpeaker: String? = nil, links: [String] = []) {
        self.platform = platform; self.meetingID = meetingID; self.state = state; self.isMuted = isMuted
        self.windowTitle = windowTitle; self.activeSpeaker = activeSpeaker; self.links = links
    }
    public var key: String? { platform.flatMap { platform in meetingID.map { "\(platform.rawValue):\($0.lowercased())" } } }
}

public enum MeetingVerifier {
    public static func timeout(for app: MeetingApp) -> TimeInterval { app.isBrowser ? 6 : 10 }

    private static let leaveWords = ["leave", "leave call", "leave meeting", "end call", "hang up", "end", "יציאה", "עזיבה", "יציאה מהשיחה", "עזיבת השיחה", "ניתוק", "עזוב", "סיום"]
    private static let waitingWords = ["waiting for the host", "waiting room", "let you in", "ask to join", "asking to be let in", "asking to join", "join now", "ready to join",
                                       "חדר המתנה", "ממתינים למארח", "יצרפו אותך", "יתן לך להיכנס", "בקשה להצטרף", "להצטרף עכשיו", "הצטרף עכשיו", "הצטרפות כעת", "מבקשים להצטרף"]
    private static let mutedWords = ["unmute", "unmute my audio", "unmute mic", "turn on microphone", "ביטול השתקה", "בטל השתקה", "הפעלת המיקרופון", "הפעל מיקרופון"]
    private static let liveWords = ["mute", "mute my audio", "mute mic", "turn off microphone", "השתקה", "השתק", "השתקת המיקרופון", "כיבוי המיקרופון"]

    public static func verify(app: MeetingApp, windows: [WindowSnapshot]) -> VerifiedMeeting? {
        let found = windows.compactMap { inspect(app: app, window: $0) }
        return found.first { $0.state == .joined } ?? found.first { $0.state == .waiting } ?? found.first
    }

    static func inspect(app: MeetingApp, window: WindowSnapshot) -> VerifiedMeeting? {
        let labels = window.labels.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
        let urlLink = URL(string: window.url).flatMap { MeetingLinkExtractor.classify($0) }
        if app.isBrowser, urlLink == nil { return nil }
        let platform = urlLink?.platform ?? platform(of: app)
        guard let platform else { return nil }

        // A control label is short and may carry a shortcut, e.g. "Leave (⌘⇧H)". Sentences are chat or captions and do not count.
        func has(_ words: [String], whole: Bool) -> Bool {
            labels.contains { label in
                guard whole else { return label.count < 160 && words.contains { label.contains($0) } }
                let name = label.prefix { $0 != "(" && $0 != "," && $0 != "⌘" }.trimmingCharacters(in: .whitespaces)
                return words.contains(name)
            }
        }
        let waiting = has(waitingWords, whole: false)
        let joined = has(leaveWords, whole: true)
        let state: VerifiedMeeting.JoinState = waiting ? .waiting : joined ? .joined : .unknown
        let muted: Bool? = has(mutedWords, whole: true) ? true : has(liveWords, whole: true) ? false : nil
        let links = Set(window.labels.flatMap(MeetingLinkExtractor.urls(in:))).filter { MeetingLinkExtractor.classify($0) == nil }.map(\.absoluteString).sorted()
        return VerifiedMeeting(platform: platform, meetingID: urlLink?.meetingID, state: state, isMuted: muted, windowTitle: window.title,
                               activeSpeaker: speaker(in: window.labels), links: links)
    }

    private static func platform(of app: MeetingApp) -> Platform? {
        switch app.bundleID {
        case "us.zoom.xos": .zoom
        case "com.microsoft.teams2", "com.microsoft.teams": .teams
        case let id where id.lowercased().contains("webex") || id == "Cisco-Systems.Spark": .webex
        case let id where id.contains("pexip"): .pexip
        default: nil
        }
    }

    static func speaker(in labels: [String]) -> String? {
        for label in labels where label.count < 120 {
            for marker in ["Talking: ", "Speaking: ", "מדבר: ", "מדברים: ", "מדברת: "] where label.hasPrefix(marker) {
                let name = label.dropFirst(marker.count).split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                if !name.isEmpty { return name }
            }
            let lower = label.lowercased()
            for tail in [", speaking", " is speaking", " is talking", ", מדבר", ", מדברת", " מדבר/ת"] where lower.hasSuffix(tail) {
                let name = String(label.dropLast(tail.count)).trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { return name }
            }
        }
        return nil
    }

    /// Short labels that mention speaking, for the diagnostic log: they show how a meeting app marks the active speaker.
    public static func speakingLabels(_ windows: [WindowSnapshot]) -> [String] {
        let words = ["speak", "talk", "מדבר", "דובר"]
        return Array(Set(windows.flatMap(\.labels).filter { label in label.count < 120 && words.contains { label.lowercased().contains($0) } })).sorted().prefix(12).map { String($0.prefix(80)) }
    }
}
