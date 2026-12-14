import Foundation

public struct MeetingApp: Sendable, Hashable, Identifiable {
    public var bundleID: String
    public var name: String
    public var isBrowser: Bool
    public var id: String { bundleID }
}

public enum MeetingApps {
    private static func app(_ id: String, _ name: String, browser: Bool = false) -> MeetingApp { MeetingApp(bundleID: id, name: name, isBrowser: browser) }

    public static let known: [MeetingApp] = [
        app("us.zoom.xos", "Zoom"), app("com.microsoft.teams2", "Teams"), app("com.microsoft.teams", tr("Teams (classic)", "Teams (ישן)")), app("com.tinyspeck.slackmacgap", "Slack"),
        app("Cisco-Systems.Spark", "Webex"), app("com.webex.meetingmanager", "Webex Meetings"), app("com.cisco.webexmeetingsapp", "Webex Meetings"),
        app("com.apple.FaceTime", "FaceTime"), app("net.whatsapp.WhatsApp", "WhatsApp"), app("desktop.WhatsApp", tr("WhatsApp (classic)", "WhatsApp (ישן)")), app("com.hnc.Discord", "Discord"),
        app("com.skype.skype", "Skype"), app("ru.keepcoder.Telegram", "Telegram"), app("com.tdesktop.Telegram", "Telegram Desktop"), app("org.whispersystems.signal-desktop", "Signal"),
        app("com.viber.osx", "Viber"), app("com.logmein.GoToMeeting", "GoTo Meeting"), app("com.logmein.goto", "GoTo"), app("com.ringcentral.glip", "RingCentral"),
        app("com.vonage.vbc", "Vonage"), app("com.dialpad.dialpad", "Dialpad"), app("com.pexip.infinityconnect", "Pexip"), app("com.pexip.Pexip-Infinity-Connect", "Pexip Connect"),
        app("com.electron.lark", "Lark"), app("com.amazon.Amazon-Chime", "Amazon Chime"), app("com.bluejeansnet.Blue", "BlueJeans"), app("org.jitsi.jitsi-meet", "Jitsi Meet"),
        app("com.google.Chrome", "Chrome", browser: true), app("com.google.Chrome.canary", "Chrome Canary", browser: true), app("com.google.Chrome.beta", "Chrome Beta", browser: true),
        app("org.chromium.Chromium", "Chromium", browser: true), app("com.apple.Safari", "Safari", browser: true), app("com.apple.SafariTechnologyPreview", "Safari Preview", browser: true),
        app("org.mozilla.firefox", "Firefox", browser: true), app("com.microsoft.edgemac", "Edge", browser: true), app("com.brave.Browser", "Brave", browser: true),
        app("company.thebrowser.Browser", "Arc", browser: true), app("company.thebrowser.dia", "Dia", browser: true), app("com.operasoftware.Opera", "Opera", browser: true),
        app("com.vivaldi.Vivaldi", "Vivaldi", browser: true), app("app.zen-browser.zen", "Zen", browser: true),
    ]

    /// System helpers that capture sound on behalf of an app.
    private static let helpers = ["com.apple.avconferenced": "com.apple.FaceTime", webKitAudio: "com.apple.Safari"]
    /// WebKit's shared audio process. It captures for Safari and for apps built on WebKit, such as the new Microsoft Teams.
    public static let webKitAudio = "com.apple.WebKit.GPU"


    /// Longest match wins so that "Chrome.canary.helper" is not taken for Chrome.
    public static func app(forProcess bundleID: String) -> MeetingApp? {
        let id = helpers[bundleID] ?? bundleID
        return known.filter { id == $0.bundleID || id.lowercased().hasPrefix($0.bundleID.lowercased() + ".") }.max { $0.bundleID.count < $1.bundleID.count }
    }
}

/// Supplies the bundle ids of processes that are reading the microphone right now. No sound is read.
public protocol MicProcessSource: Sendable { func activeInputBundleIDs() -> Set<String> }

public enum MicEvent: Sendable, Equatable {
    case suggest(MeetingApp)
    case hideSuggestion(MeetingApp)
    case released(MeetingApp)
    case returned(MeetingApp)
}

/// Pure rules over a once-a-second list of listening processes.
public struct MicActivityDetector: Sendable {
    public static let settleDelay: TimeInterval = 2
    public static let suggestionLifetime: TimeInterval = 20
    public static let cooldown: TimeInterval = 120

    private var since: [String: Date] = [:]
    private var suggested: [String: Date] = [:]
    private var visible: [String: Date] = [:]
    private var releasedWhileRecording: Set<String> = []

    public init() {}

    public mutating func tick(bundleIDs: Set<String>, now: Date, muted: Set<String>, enabled: Bool, isRecording: Bool) -> [MicEvent] {
        var events: [MicEvent] = []
        let apps = Dictionary(bundleIDs.compactMap(MeetingApps.app(forProcess:)).map { ($0.bundleID, $0) }, uniquingKeysWith: { first, _ in first })

        for (id, start) in since where apps[id] == nil {
            since[id] = nil
            guard now.timeIntervalSince(start) >= Self.settleDelay, let app = MeetingApps.app(forProcess: id) else { continue }
            if isRecording { releasedWhileRecording.insert(id) }
            events.append(.released(app))
        }
        for (id, app) in apps where since[id] == nil {
            since[id] = now
            if releasedWhileRecording.remove(id) != nil { events.append(.returned(app)) }
        }
        if !isRecording { releasedWhileRecording = [] }

        for (id, shown) in visible where isRecording || apps[id] == nil || now.timeIntervalSince(shown) >= Self.suggestionLifetime {
            visible[id] = nil
            if let app = MeetingApps.app(forProcess: id) { events.append(.hideSuggestion(app)) }
        }
        // One suggestion at a time, even when several apps listen together.
        guard enabled, !isRecording, visible.isEmpty else { return events }
        let ready = apps.values.filter { app in
            guard !muted.contains(app.bundleID), let start = since[app.bundleID], now.timeIntervalSince(start) >= Self.settleDelay else { return false }
            return suggested[app.bundleID].map { now.timeIntervalSince($0) >= Self.cooldown } ?? true
        }
        if let app = ready.min(by: { ($0.isBrowser ? 1 : 0, $0.bundleID) < ($1.isBrowser ? 1 : 0, $1.bundleID) }) {
            suggested[app.bundleID] = now
            visible[app.bundleID] = now
            events.append(.suggest(app))
        }
        return events
    }

    public func isListening(_ bundleID: String) -> Bool { since[bundleID] != nil }
    public var listeningApps: [MeetingApp] { since.keys.compactMap(MeetingApps.app(forProcess:)) }
}
