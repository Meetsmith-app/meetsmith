import Foundation

/// Events of the user's main Google calendar, read through their Claude account. Keeps the last answer when a read fails.
public actor GoogleCalendar {
    public static let calendarID = "google"
    public static let interval: TimeInterval = 15 * 60
    private let connector: any Connector
    private var events: [CalendarEvent]
    private var lastTry: Date?
    public private(set) var lastSuccess: Date?
    public private(set) var problem: String?

    /// `cached` is what the database still holds from an earlier run.
    public init(connector: any Connector, cached: [CalendarEvent] = []) { self.connector = connector; events = cached.filter { $0.calendarID == Self.calendarID } }

    @discardableResult
    public func refresh(now: Date, force: Bool = false) async -> Bool {
        if !force, let lastTry, now.timeIntervalSince(lastTry) < Self.interval { return false }
        lastTry = now
        do {
            events = try Self.parse(try await connector.call(.calendarEvents(from: now.addingTimeInterval(-86400), to: now.addingTimeInterval(7 * 86400))))
            lastSuccess = now; problem = nil
            return true
        } catch { problem = error.localizedDescription; return false }
    }

    public func merged(into system: [CalendarEvent], from: Date, to: Date) -> [CalendarEvent] { Self.merge(system, events, from: from, to: to) }

    /// The last events read, for callers that merge on their own schedule.
    public func current() -> [CalendarEvent] { events }

    /// The system calendar wins: an event it already has is not added again.
    public static func merge(_ system: [CalendarEvent], _ google: [CalendarEvent], from: Date, to: Date) -> [CalendarEvent] {
        (system + google.filter { item in item.start < to && item.end > from && !system.contains { isSame($0, item) } }).sorted { $0.start < $1.start }
    }

    /// The same identifier, the same video room at the same time, or the same name at the same time.
    static func isSame(_ a: CalendarEvent, _ b: CalendarEvent) -> Bool {
        if let uid = a.uid, uid == b.uid { return true }
        guard abs(a.start.timeIntervalSince(b.start)) < 60 else { return false }
        if let link = a.link, let other = b.link, link.platform == other.platform, link.meetingID == other.meetingID { return true }
        return HebrewText.normalize(a.title) == HebrewText.normalize(b.title)
    }

    // MARK: Reading the answer

    /// Google leaves out `events` entirely when the range is empty.
    private struct Answer: Decodable { var events: [Item]? }
    private struct Item: Decodable {
        struct Moment: Decodable { var dateTime: String?; var date: String? }
        struct Person: Decodable { var email: String?; var displayName: String?; var responseStatus: String?; var organizer: Bool?; var `self`: Bool?; var resource: Bool? }
        struct Conference: Decodable { struct Entry: Decodable { var entryPointType: String?; var uri: String? }; var entryPoints: [Entry]? }
        var id: String?; var iCalUID: String?; var recurringEventId: String?; var originalStartTime: Moment?
        var summary: String?; var status: String?; var eventType: String?; var start: Moment?; var end: Moment?
        var location: String?; var description: String?; var hangoutLink: String?; var conferenceData: Conference?; var attendees: [Person]?
    }

    static func parse(_ data: Data) throws -> [CalendarEvent] {
        guard data.count < 4_000_000, let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw ConnectorError.badData }
        let items: [Item] = Array((answer.events ?? []).prefix(250))
        var events: [CalendarEvent] = []
        for item in items { if let event = event(from: item) { events.append(event) } }
        return events
    }

    /// Split out of `parse`, with every type written down, so the compiler checks it quickly.
    private static func event(from item: Item) -> CalendarEvent? {
        guard let id: String = item.id, !id.isEmpty else { return nil }
        guard item.status != "cancelled", item.eventType != "workingLocation" else { return nil }
        guard let start: Date = date(item.start), let end: Date = date(item.end), end >= start else { return nil }
        let people: [Attendee] = (item.attendees ?? []).prefix(100).filter { (person: Item.Person) -> Bool in person.resource != true }.map { (person: Item.Person) -> Attendee in Self.attendee(person) }
        let video: String? = item.conferenceData?.entryPoints?.first { (entry: Item.Conference.Entry) -> Bool in entry.entryPointType == "video" }?.uri
        let parent: String? = item.recurringEventId
        let base: String = item.iCalUID ?? "\(parent ?? id)@google.com"
        let conference: String = clip(item.hangoutLink ?? video, 1000)
        let series: String? = parent == nil ? nil : base
        var event = CalendarEvent(id: "google:\(id)", calendarID: calendarID, calendarName: "Google Calendar", title: clip(item.summary, 300), start: start, end: end,
                                  isAllDay: item.start?.date != nil, attendees: people, location: clip(item.location, 1000), notes: clip(item.description, 8000),
                                  conferenceURL: conference, seriesID: series)
        var occurrenceDate: Date? = nil
        if parent != nil { occurrenceDate = date(item.originalStartTime) ?? occurrence(id) ?? start }
        event.uid = uid(base, occurrence: occurrenceDate)
        return event
    }

    private static func attendee(_ person: Item.Person) -> Attendee {
        let response: Attendee.Response
        switch person.responseStatus {
        case "accepted": response = .accepted
        case "declined": response = .declined
        case "tentative": response = .tentative
        default: response = .pending
        }
        return Attendee(name: clip(person.displayName, 120), email: clip(person.email, 200), response: response, isSelf: person.`self` == true, isOrganizer: person.organizer == true)
    }

    /// One identifier for an event in both sources; an occurrence of a series adds its original time.
    static func uid(_ base: String, occurrence: Date?) -> String { base.lowercased() + (occurrence.map { "#\(Int($0.timeIntervalSince1970))" } ?? "") }

    /// Occurrences are named `<series>_20261214T090000Z`.
    private static func occurrence(_ id: String) -> Date? {
        guard let stamp = id.split(separator: "_").last, stamp.count == 16 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = .gmt; formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.date(from: String(stamp))
    }
    private static func clip(_ text: String?, _ limit: Int) -> String { String((text ?? "").prefix(limit)) }
    private static func date(_ moment: Item.Moment?) -> Date? {
        if let text = moment?.dateTime { return try? Date(text, strategy: .iso8601) }
        guard let day = moment?.date else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: day)
    }
}
