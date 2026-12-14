import AppKit
import MeetsmithCore
import UserNotifications

/// macOS notifications a few minutes before meetings from the calendar, with buttons that start recording.
/// They reach the user also when the floating offer is missed: in Notification Center, on the lock screen, or with the window closed.
@MainActor final class MeetingNotifier {
    static let plainCategory = "meetsmith.meeting", linkCategory = "meetsmith.meeting.link"
    static let recordAction = "meetsmith.record", joinAction = "meetsmith.join"
    /// Notifications about a call that is happening now, which no calendar event names.
    static let livePrefix = "meetsmith.live."

    private let tapHandler: NotificationTapHandler
    /// What is waiting now: notification id to the text it shows, so that a renamed meeting is scheduled again.
    private var scheduled: [String: String] = [:]
    private var asked = false

    init(onTap: @escaping @MainActor @Sendable (_ notificationID: String, _ action: String) -> Void) { tapHandler = NotificationTapHandler(open: onTap) }

    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = tapHandler
        let record = UNNotificationAction(identifier: Self.recordAction, title: tr("Record", "תיעוד"), options: [.foreground])
        let join = UNNotificationAction(identifier: Self.joinAction, title: tr("Join and record", "הצטרפות ותיעוד"), options: [.foreground])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.plainCategory, actions: [record], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.linkCategory, actions: [join, record], intentIdentifiers: []),
        ])
        // Left from the last run. The current plan is scheduled again on the first look at the calendar.
        // The async forms, because a completion handler written here would be tied to the main actor and the system calls it from another thread.
        Task {
            let requests: [UNNotificationRequest] = await UNUserNotificationCenter.current().pendingNotificationRequests()
            let old: [String] = requests.map(\.identifier).filter { $0.hasPrefix(NotificationPlanner.prefix) }
            if !old.isEmpty { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: old) }
        }
    }

    /// Called after each look at the events. Changes only what differs from what already waits.
    func update(events: [CalendarEvent], minutesBefore: Int, now: Date = Date()) {
        let plan = NotificationPlanner.plan(events: events, now: now, minutesBefore: minutesBefore)
        let wanted = Dictionary(plan.map { ($0.id, Self.text($0.event, minutesBefore: minutesBefore)) }, uniquingKeysWith: { first, _ in first })
        guard wanted != scheduled else { return }
        let center = UNUserNotificationCenter.current()
        if !plan.isEmpty, !asked {
            asked = true
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        }
        let stale = Set(scheduled.keys).subtracting(wanted.keys)
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: Array(stale)) }
        for item in plan where scheduled[item.id] != wanted[item.id] {
            let content = UNMutableNotificationContent()
            content.title = item.event.title
            content.body = wanted[item.id] ?? ""
            content.sound = .default
            content.categoryIdentifier = item.event.link == nil ? Self.plainCategory : Self.linkCategory
            let moment = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: item.fireAt)
            center.add(UNNotificationRequest(identifier: item.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: moment, repeats: false)), withCompletionHandler: nil)
        }
        scheduled = wanted
    }

    /// A meeting app or the camera started a call. Sent beside the floating offer, so that it reaches the user even when the offer is missed.
    func announce(appName: String?) {
        let center = UNUserNotificationCenter.current()
        if !asked {
            asked = true
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        }
        let content = UNMutableNotificationContent()
        content.title = appName.map { tr("Meeting in \($0)", "פגישה ב-\($0)") } ?? tr("Looks like a meeting started", "נראה שהתחילה פגישה")
        content.body = tr("Click Record and Meetsmith will start recording.", "ללחוץ על תיעוד כדי ש-Meetsmith יתחיל לתעד.")
        content.sound = .default
        content.categoryIdentifier = Self.plainCategory
        center.add(UNNotificationRequest(identifier: Self.livePrefix + UUID().uuidString, content: content, trigger: nil), withCompletionHandler: nil)
        DiagnosticLog.shared.write("notification sent for \(appName ?? "camera")")
    }

    private static func text(_ event: CalendarEvent, minutesBefore: Int) -> String {
        let when = minutesBefore == 1 ? tr("Starts in a minute", "מתחילה בעוד דקה") : tr("Starts in \(minutesBefore) minutes", "מתחילה בעוד \(minutesBefore) דקות")
        let platform = event.link?.platform.label ?? ""
        return [tr("\(when), at \(Clock.time(event.start))", "\(when), ב-\(Clock.time(event.start))"), platform].filter { !$0.isEmpty }.joined(separator: " \u{200F}· ")
    }
}

/// The system calls this from any thread. It passes on only two strings, to the main actor.
final class NotificationTapHandler: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let open: @MainActor @Sendable (String, String) -> Void
    init(open: @escaping @MainActor @Sendable (String, String) -> Void) { self.open = open }

    /// Shown also while Meetsmith is the app in front.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.identifier, action = response.actionIdentifier
        await open(id, action)
    }
}
