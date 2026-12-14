import Foundation

/// When the floating prompt for a calendar event appears and leaves.
public struct CalendarPrompt: Sendable, Hashable, Identifiable {
    public var event: CalendarEvent
    public var showAt: Date
    public var hideAt: Date
    public var id: String { "\(event.id)@\(event.start.timeIntervalSince1970)" }
}

public enum PromptScheduler {
    public static let lookahead: TimeInterval = 10 * 60
    public static let lead: TimeInterval = 58
    public static let linger: TimeInterval = 4 * 60

    /// A meeting is an event with other people or with a video link. An event the user made for themselves with a Zoom or Meet link counts too.
    static func qualifies(_ event: CalendarEvent) -> Bool {
        !event.title.trimmingCharacters(in: .whitespaces).isEmpty && !event.isAllDay && event.end > event.start && (!event.others.isEmpty || event.link != nil) && !event.isDeclined
    }

    /// Recomputed from the current events each time, so a moved or deleted event has no leftover prompt.
    public static func plan(events: [CalendarEvent], now: Date, enabled: Bool, recordingEventID: String? = nil, dismissed: Set<String> = []) -> [CalendarPrompt] {
        guard enabled else { return [] }
        return events.filter { qualifies($0) && $0.id != recordingEventID }
            .map { CalendarPrompt(event: $0, showAt: $0.start.addingTimeInterval(-lead), hideAt: $0.start.addingTimeInterval(linger)) }
            .filter { $0.showAt.timeIntervalSince(now) <= lookahead && $0.hideAt > now && !dismissed.contains($0.id) }
            .sorted { $0.showAt < $1.showAt }
    }

    public static func due(_ plan: [CalendarPrompt], now: Date) -> [CalendarPrompt] { plan.filter { $0.showAt <= now && now < $0.hideAt } }
    /// The next moment at which something has to change on screen.
    public static func nextWake(_ plan: [CalendarPrompt], now: Date) -> Date? { plan.flatMap { [$0.showAt, $0.hideAt] }.filter { $0 > now }.min() }
}

public struct AgendaItem: Sendable, Hashable, Identifiable {
    public var event: CalendarEvent
    public var canJoin: Bool
    public var id: String { event.id }
}

public struct Agenda: Sendable, Equatable {
    /// Running now, or starting within five minutes.
    public var current: CalendarEvent?
    public var today: [AgendaItem] = []
    public var tomorrow: [AgendaItem] = []
    public init() {}
}

public enum AgendaPlanner {
    public static let upcomingWindow: TimeInterval = 5 * 60
    public static let joinWindow: TimeInterval = 10 * 60
    public static let busyDay = 8

    public static func plan(events: [CalendarEvent], now: Date, showWithoutGuests: Bool, calendar: Calendar = .current) -> Agenda {
        let visible = events.filter { !$0.isAllDay && !$0.isDeclined && (showWithoutGuests || !$0.others.isEmpty) && $0.end > now }.sorted { $0.start < $1.start }
        let dayStart = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86400)
        let after = calendar.date(byAdding: .day, value: 2, to: dayStart) ?? dayStart.addingTimeInterval(2 * 86400)
        func item(_ event: CalendarEvent) -> AgendaItem {
            AgendaItem(event: event, canJoin: event.link != nil && event.start.timeIntervalSince(now) <= joinWindow && event.end > now)
        }
        var agenda = Agenda()
        agenda.current = visible.filter { $0.start.timeIntervalSince(now) <= upcomingWindow }.max { priority($0) < priority($1) || (priority($0) == priority($1) && $0.start > $1.start) }
        agenda.today = visible.filter { $0.start < tomorrow }.map(item)
        agenda.tomorrow = agenda.today.count > busyDay ? [] : visible.filter { $0.start >= tomorrow && $0.start < after }.map(item)
        return agenda
    }

    private static func priority(_ event: CalendarEvent) -> Int {
        if event.hasExternalGuests { return 3 }
        if !event.others.isEmpty { return 2 }
        return event.isPrimaryCalendar ? 1 : 0
    }

    public static func remaining(_ event: CalendarEvent, now: Date) -> String {
        let minutes = Int(((event.start > now ? event.start : event.end).timeIntervalSince(now) / 60).rounded(.up))
        let amount = minutes == 1 ? tr("a minute", "דקה") : tr("\(minutes) min", "\(minutes) דק׳")
        return event.start > now ? tr("in \(amount)", "בעוד \(amount)") : tr("\(amount) left", "נותרו \(amount)")
    }
}

public enum EventMatcher {
    /// Same platform and meeting id within an hour of the event. Two candidates means no answer.
    public static func exact(platform: Platform, meetingID: String, events: [CalendarEvent], now: Date) -> CalendarEvent? {
        let wanted = key(meetingID)
        let found = events.filter {
            guard let link = $0.link, !wanted.isEmpty else { return false }
            return link.platform == platform && key(link.meetingID) == wanted && now >= $0.start.addingTimeInterval(-3600) && now <= $0.end.addingTimeInterval(3600)
        }
        return found.count == 1 ? found.first : nil
    }

    /// Starts within 90 seconds or started up to 15 minutes ago; closest start wins, a tie means no answer.
    public static func byTime(events: [CalendarEvent], now: Date) -> CalendarEvent? {
        let found = events.filter { !$0.isAllDay && !$0.isDeclined && $0.start.timeIntervalSince(now) <= 90 && now.timeIntervalSince($0.start) <= 15 * 60 && $0.end > now }
            .sorted { abs($0.start.timeIntervalSince(now)) < abs($1.start.timeIntervalSince(now)) }
        guard let best = found.first else { return nil }
        if found.count > 1, found[1].start == best.start { return nil }
        return best
    }

    public static func match(_ meeting: VerifiedMeeting?, events: [CalendarEvent], now: Date) -> CalendarEvent? {
        guard let meeting, let platform = meeting.platform, let id = meeting.meetingID else { return byTime(events: events, now: now) }
        if let event = exact(platform: platform, meetingID: id, events: events, now: now) { return event }
        // The open link is known and differs from the calendar, so time alone may only pick an event without a link.
        return byTime(events: events.filter { $0.link == nil }, now: now)
    }

    private static func key(_ id: String) -> String { id.lowercased().filter { $0.isLetter || $0.isNumber } }
}

/// System notifications before meetings from the calendar. Recomputed from the current events, like the floating prompt.
public struct PlannedNotification: Sendable, Hashable, Identifiable {
    public var event: CalendarEvent
    public var fireAt: Date
    public var id: String { "\(NotificationPlanner.prefix)\(event.id)@\(Int(event.start.timeIntervalSince1970))" }
}

public enum NotificationPlanner {
    public static let prefix = "meetsmith.meeting."
    /// macOS keeps a limited number of pending notifications, so only the near future is scheduled.
    public static let horizon: TimeInterval = 24 * 3600
    public static let maxPending = 40

    public static func plan(events: [CalendarEvent], now: Date, minutesBefore: Int) -> [PlannedNotification] {
        guard minutesBefore > 0 else { return [] }
        let lead = TimeInterval(minutesBefore * 60)
        var seen = Set<String>()
        return events.filter { PromptScheduler.qualifies($0) }
            .map { PlannedNotification(event: $0, fireAt: $0.start.addingTimeInterval(-lead)) }
            .filter { $0.fireAt > now && $0.fireAt.timeIntervalSince(now) <= horizon && seen.insert($0.id).inserted }
            .sorted { $0.fireAt < $1.fireAt }
            .prefix(maxPending).map { $0 }
    }

    /// The event id inside a notification id, so that a tap finds its event.
    public static func eventID(from notificationID: String) -> String? {
        guard notificationID.hasPrefix(prefix), let at = notificationID.lastIndex(of: "@") else { return nil }
        let id = String(notificationID[notificationID.index(notificationID.startIndex, offsetBy: prefix.count)..<at])
        return id.isEmpty ? nil : id
    }
}
