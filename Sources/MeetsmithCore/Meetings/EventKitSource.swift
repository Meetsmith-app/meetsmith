import EventKit
import Foundation

/// Google, Microsoft and iCloud calendars all arrive through the accounts of the macOS Calendar app.
public final class EventKitSource: CalendarSource, @unchecked Sendable {
    public static let changed = Notification.Name.EKEventStoreChanged
    private let store = EKEventStore() // EKEventStore is documented as thread-safe for reads

    public init() {}

    public func access() async -> CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    public func requestAccess() async -> CalendarAccess {
        (try? await store.requestFullAccessToEvents()) == true ? .granted : .denied
    }

    public func calendars() async -> [CalendarInfo] {
        guard await access() == .granted else { return [] }
        return store.calendars(for: .event).map { CalendarInfo(id: $0.calendarIdentifier, name: $0.title, account: $0.source?.title ?? "") }
    }

    public func events(from: Date, to: Date, refresh: Bool) async throws -> [CalendarEvent] {
        if refresh { store.refreshSourcesIfNecessary() }
        let primary = store.defaultCalendarForNewEvents?.calendarIdentifier
        return store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil)).compactMap { item in
            guard let start = item.startDate, let end = item.endDate, item.status != .canceled else { return nil }
            let base = item.eventIdentifier ?? item.calendarItemIdentifier
            // Occurrences of one series share an identifier, so the original date tells them apart.
            let repeats = item.hasRecurrenceRules || item.isDetached
            let id = repeats ? "\(base)#\(Int((item.occurrenceDate ?? start).timeIntervalSince1970))" : base
            var event = CalendarEvent(id: id, calendarID: item.calendar?.calendarIdentifier ?? "", calendarName: item.calendar?.title ?? "",
                                 isPrimaryCalendar: item.calendar?.calendarIdentifier == primary, title: item.title ?? "", start: start, end: end, isAllDay: item.isAllDay,
                                 attendees: Self.attendees(item), location: item.location ?? "", notes: item.notes ?? "", conferenceURL: item.url?.absoluteString ?? "",
                                 seriesID: repeats ? item.calendarItemExternalIdentifier?.components(separatedBy: "/RID=").first : nil)
            // Google accounts in Calendar keep Google's iCalUID here, so the same event read through Claude is recognised and not shown twice.
            if let external = item.calendarItemExternalIdentifier?.components(separatedBy: "/RID=").first, !external.isEmpty {
                event.uid = GoogleCalendar.uid(external, occurrence: repeats ? item.occurrenceDate ?? start : nil)
            }
            return event
        }
    }

    private static func attendees(_ item: EKEvent) -> [Attendee] {
        (item.attendees ?? []).filter { $0.participantType != .room && $0.participantType != .resource }.map { person in
            let response: Attendee.Response = switch person.participantStatus {
            case .accepted, .completed, .inProcess: .accepted
            case .declined: .declined
            case .tentative: .tentative
            default: .pending
            }
            let address = person.url.absoluteString
            let email = address.lowercased().hasPrefix("mailto:") ? String(address.dropFirst(7)).removingPercentEncoding ?? "" : ""
            return Attendee(name: person.name ?? "", email: email, response: response, isSelf: person.isCurrentUser,
                            isOrganizer: item.organizer?.url == person.url)
        }
    }
}
