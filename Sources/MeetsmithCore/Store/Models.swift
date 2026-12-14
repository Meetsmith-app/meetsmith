import Foundation

public enum Channel: String, Codable, Sendable, CaseIterable {
    case me, others
    public var label: String { self == .me ? tr("Me", "אני") : tr("Others", "האחרים") }
}

public struct Attendee: Codable, Sendable, Hashable {
    public enum Response: String, Codable, Sendable { case accepted, declined, tentative, pending }
    public var name: String
    public var email: String
    public var response: Response
    public var isSelf: Bool
    public var isOrganizer: Bool
    public init(name: String = "", email: String = "", response: Response = .pending, isSelf: Bool = false, isOrganizer: Bool = false) {
        self.name = name; self.email = email.lowercased(); self.response = response
        self.isSelf = isSelf; self.isOrganizer = isOrganizer
    }
    public var domain: String { email.split(separator: "@").count == 2 ? String(email.split(separator: "@")[1]) : "" }
    public var displayName: String { name.isEmpty ? email : name }
}

public struct MeetingLink: Codable, Sendable, Hashable {
    public var url: String
    public var platform: Platform
    public var meetingID: String
    public var isPersonalRoom: Bool
    public init(url: String, platform: Platform, meetingID: String, isPersonalRoom: Bool = false) {
        self.url = url; self.platform = platform; self.meetingID = meetingID; self.isPersonalRoom = isPersonalRoom
    }
}

public enum Platform: String, Codable, Sendable, CaseIterable {
    case zoom, teams, meet, webex, pexip, riverside, calendly, calcom
    public var label: String {
        switch self {
        case .zoom: "Zoom"; case .teams: "Teams"; case .meet: "Meet"; case .webex: "Webex"
        case .pexip: "Pexip"; case .riverside: "Riverside"; case .calendly: "Calendly"; case .calcom: "Cal.com"
        }
    }
}

public struct CalendarEvent: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var calendarID: String
    public var calendarName: String
    public var isPrimaryCalendar: Bool
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var attendees: [Attendee]
    public var location: String
    public var notes: String
    public var conferenceURL: String
    public var seriesID: String?
    public var link: MeetingLink?
    /// The same meeting's identifier in every source (iCalendar UID, plus the original start of an occurrence). Lets two sources of one calendar be merged.
    public var uid: String?
    public init(id: String, calendarID: String = "c", calendarName: String = "", isPrimaryCalendar: Bool = true, title: String,
                start: Date, end: Date, isAllDay: Bool = false, attendees: [Attendee] = [], location: String = "",
                notes: String = "", conferenceURL: String = "", seriesID: String? = nil, link: MeetingLink? = nil) {
        self.id = id; self.calendarID = calendarID; self.calendarName = calendarName; self.isPrimaryCalendar = isPrimaryCalendar
        self.title = title; self.start = start; self.end = end; self.isAllDay = isAllDay; self.attendees = attendees
        self.location = location; self.notes = notes; self.conferenceURL = conferenceURL; self.seriesID = seriesID
        self.link = link ?? MeetingLinkExtractor.extract(conference: conferenceURL, notes: notes, location: location, account: attendees.first(where: \.isSelf)?.email)
    }
    public var others: [Attendee] { attendees.filter { !$0.isSelf } }
    public var isDeclined: Bool { attendees.contains { $0.isSelf && $0.response == .declined } }
    public var organizer: Attendee? { attendees.first(where: \.isOrganizer) }
    /// External means a guest whose domain differs from the user's own.
    public var hasExternalGuests: Bool {
        guard let mine = attendees.first(where: \.isSelf)?.domain, !mine.isEmpty else { return false }
        return others.contains { !$0.domain.isEmpty && $0.domain != mine }
    }
}

public struct Note: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var titleIsAutomatic: Bool
    public var started: Date
    public var ended: Date?
    public var updated: Date
    public var event: CalendarEvent?
    public var personalNote: String
    public var keepForever: Bool
    public var deletedAt: Date?
    public var transcriptDeletedAt: Date?
    public var recovered: Bool
    public var meetingKey: String?
    public init(id: String = UUID().uuidString, title: String = "", titleIsAutomatic: Bool = true, started: Date, ended: Date? = nil,
                event: CalendarEvent? = nil, personalNote: String = "", keepForever: Bool = false, recovered: Bool = false, meetingKey: String? = nil) {
        self.id = id; self.title = title; self.titleIsAutomatic = titleIsAutomatic; self.started = started; self.ended = ended
        self.updated = started; self.event = event; self.personalNote = personalNote; self.keepForever = keepForever
        self.recovered = recovered; self.meetingKey = meetingKey
    }
    public var displayTitle: String { title.isEmpty ? tr("Untitled meeting", "פגישה ללא כותרת") : title }
}

public struct Segment: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var noteID: String
    public var channel: Channel
    public var speaker: String?
    /// Seconds from the start of the note, so a stop and resume leaves a visible gap.
    public var start: Double
    public var end: Double
    public var text: String
    public init(id: String = UUID().uuidString, noteID: String, channel: Channel, speaker: String? = nil, start: Double, end: Double, text: String) {
        self.id = id; self.noteID = noteID; self.channel = channel; self.speaker = speaker
        self.start = start; self.end = end; self.text = text
    }
    public var speakerLabel: String { speaker ?? channel.label }
}

public struct SummaryLine: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var text: String
    public var sources: [String]
    public init(id: String = UUID().uuidString, text: String, sources: [String] = []) { self.id = id; self.text = text; self.sources = sources }
}

public struct SummarySection: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var heading: String
    public var lines: [SummaryLine]
    public init(id: String = UUID().uuidString, heading: String, lines: [SummaryLine]) { self.id = id; self.heading = heading; self.lines = lines }
}

public struct ActionItem: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var action: String
    public var owner: String?
    public var detail: String
    public var sources: [String]
    public init(id: String = UUID().uuidString, action: String, owner: String? = nil, detail: String = "", sources: [String] = []) {
        self.id = id; self.action = action; self.owner = owner; self.detail = detail; self.sources = sources
    }
}

public struct Summary: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var noteID: String
    public var templateID: String
    public var templateName: String
    public var sections: [SummarySection]
    public var actions: [ActionItem]
    public var edited: Bool
    public var created: Date
    public init(id: String = UUID().uuidString, noteID: String, templateID: String, templateName: String, sections: [SummarySection],
                actions: [ActionItem], edited: Bool = false, created: Date) {
        self.id = id; self.noteID = noteID; self.templateID = templateID; self.templateName = templateName
        self.sections = sections; self.actions = actions; self.edited = edited; self.created = created
    }
    public var allLines: [(id: String, sources: [String])] {
        sections.flatMap { $0.lines.map { ($0.id, $0.sources) } } + actions.map { ($0.id, $0.sources) }
    }
    public var plainText: String {
        (sections.flatMap { [$0.heading] + $0.lines.map(\.text) } + actions.map { "\($0.action) \($0.owner ?? "") \($0.detail)" }).joined(separator: "\n")
    }
}

public struct Folder: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var symbol: String
    public var details: String
    public var parentID: String?
    public var favorite: Bool
    public init(id: String = UUID().uuidString, name: String, symbol: String = "folder", details: String = "", parentID: String? = nil, favorite: Bool = false) {
        self.id = id; self.name = name; self.symbol = symbol; self.details = details; self.parentID = parentID; self.favorite = favorite
    }
}

public struct FolderRule: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable { case series, event }
    public var id: String
    public var folderID: String
    public var kind: Kind
    public var value: String
    public var label: String
    public init(id: String = UUID().uuidString, folderID: String, kind: Kind, value: String, label: String = "") {
        self.id = id; self.folderID = folderID; self.kind = kind; self.value = value; self.label = label
    }
}

public struct FolderFile: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var folderID: String
    public var name: String
    public var text: String
    public init(id: String = UUID().uuidString, folderID: String, name: String, text: String) {
        self.id = id; self.folderID = folderID; self.name = name; self.text = text
    }
}

public struct Template: Codable, Sendable, Hashable, Identifiable {
    public struct Section: Codable, Sendable, Hashable, Identifiable {
        public var id = UUID().uuidString
        public var heading: String
        public var guidance: String
        public init(heading: String, guidance: String) { self.heading = heading; self.guidance = guidance }
    }
    public var id: String
    public var name: String
    public var context: String
    public var sections: [Section]
    public var isBuiltin: Bool
    public init(id: String = UUID().uuidString, name: String, context: String, sections: [Section], isBuiltin: Bool = false) {
        self.id = id; self.name = name; self.context = context; self.sections = sections; self.isBuiltin = isBuiltin
    }
}

public struct Recipe: Codable, Sendable, Hashable, Identifiable {
    public enum Phase: String, Codable, Sendable, CaseIterable {
        case between, before, during, after
        public var label: String {
            switch self { case .between: tr("Between meetings", "בין פגישות"); case .before: tr("Before a meeting", "לפני פגישה"); case .during: tr("During a meeting", "במהלך פגישה"); case .after: tr("After a meeting", "אחרי פגישה") }
        }
    }
    public var id: String
    public var name: String
    public var details: String
    public var prompt: String
    public var phase: Phase
    public var isBuiltin: Bool
    public var deleted: Bool
    public init(id: String = UUID().uuidString, name: String, details: String, prompt: String, phase: Phase, isBuiltin: Bool = false, deleted: Bool = false) {
        self.id = id; self.name = name; self.details = details; self.prompt = prompt; self.phase = phase
        self.isBuiltin = isBuiltin; self.deleted = deleted
    }
}

public struct TaskItem: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var noteID: String?
    public var lineID: String?
    public var text: String
    public var owner: String?
    public var done: Bool
    public var created: Date
    public init(id: String = UUID().uuidString, noteID: String? = nil, lineID: String? = nil, text: String, owner: String? = nil, done: Bool = false, created: Date) {
        self.id = id; self.noteID = noteID; self.lineID = lineID; self.text = text; self.owner = owner; self.done = done; self.created = created
    }
}

public struct Person: Sendable, Hashable, Identifiable {
    public var email: String
    public var name: String
    public var noteCount: Int
    public var lastMet: Date?
    public var id: String { email }
    public var displayName: String { name.isEmpty ? email : name }
}

public struct Company: Sendable, Hashable, Identifiable {
    public var domain: String
    public var noteCount: Int
    public var lastMet: Date?
    public var id: String { domain }
    public var name: String {
        let first = domain.split(separator: ".").first.map(String.init) ?? domain
        return first.prefix(1).uppercased() + first.dropFirst()
    }
    /// Mail providers are not companies.
    public static let publicMailDomains: Set<String> = ["gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "live.com", "yahoo.com", "icloud.com", "me.com", "walla.co.il", "walla.com", "proton.me", "protonmail.com", "aol.com", "012.net.il", "netvision.net.il"]
}
