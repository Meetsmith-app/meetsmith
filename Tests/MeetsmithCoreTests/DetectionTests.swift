import Foundation
import Testing
@testable import MeetsmithCore

/// Camera offers, meetings without guests, notifications before meetings, and Google events next to the Calendar app's.
@Suite struct DetectionTests {
    private func at(_ second: Double) -> Date { base.addingTimeInterval(second) }

    @Test func cameraOffersOnceAfterSettling() {
        var detector = CameraActivityDetector()
        let shown1 = detector.tick(cameraOn: true, now: at(0), enabled: true, covered: false)
        #expect(!shown1)
        let shown2 = detector.tick(cameraOn: true, now: at(2), enabled: true, covered: false)
        #expect(shown2)
        let shown3 = detector.tick(cameraOn: true, now: at(20), enabled: true, covered: false)
        #expect(shown3)
        let shown4 = detector.tick(cameraOn: true, now: at(32), enabled: true, covered: false)
        #expect(!shown4) // gone after 30 s
        let shown5 = detector.tick(cameraOn: true, now: at(100), enabled: true, covered: false)
        #expect(!shown5) // once per camera session
    }

    @Test func cameraOffHiddenAndCooldown() {
        var detector = CameraActivityDetector()
        _ = detector.tick(cameraOn: true, now: at(0), enabled: true, covered: false)
        let shown6 = detector.tick(cameraOn: true, now: at(3), enabled: true, covered: false)
        #expect(shown6)
        let shown7 = detector.tick(cameraOn: false, now: at(4), enabled: true, covered: false)
        #expect(!shown7)
        _ = detector.tick(cameraOn: true, now: at(10), enabled: true, covered: false)
        let shown8 = detector.tick(cameraOn: true, now: at(13), enabled: true, covered: false)
        #expect(!shown8) // within the cooldown
        _ = detector.tick(cameraOn: false, now: at(200), enabled: true, covered: false)
        _ = detector.tick(cameraOn: true, now: at(201), enabled: true, covered: false)
        let shown9 = detector.tick(cameraOn: true, now: at(204), enabled: true, covered: false)
        #expect(shown9)
    }

    @Test func cameraCoveredOrDisabledNeverOffers() {
        var covered = CameraActivityDetector(), off = CameraActivityDetector()
        for second in 0...10 {
            let shown10 = covered.tick(cameraOn: true, now: at(Double(second)), enabled: true, covered: second < 5)
            #expect(!shown10)
            let shown11 = off.tick(cameraOn: true, now: at(Double(second)), enabled: false, covered: false)
            #expect(!shown11)
        }
    }

    @Test func coordinatorShowsCameraPrompt() {
        var coordinator = MeetingCoordinator(); var found = false
        for second in 0...4 {
            var value = MeetingSample(now: at(Double(second))); value.cameraOn = true
            _ = coordinator.tick(value)
            if case .camera? = coordinator.prompt { found = true }
        }
        #expect(found)
        coordinator.dismissPrompt()
        var value = MeetingSample(now: at(5)); value.cameraOn = true
        _ = coordinator.tick(value)
        #expect(coordinator.prompt == nil)
    }

    @Test func eventWithLinkAndNoGuestsQualifies() {
        let solo = event("s", at: at(600), guests: [], location: "https://zoom.us/j/123456789")
        let plain = event("p", at: at(600), guests: [])
        #expect(PromptScheduler.qualifies(solo))
        #expect(!PromptScheduler.qualifies(plain))
    }

    @Test func notificationsPlannedBeforeMeetings() {
        let soon = event("a", at: at(600)), later = event("b", at: at(3 * day)), past = event("c", at: at(60))
        let plan = NotificationPlanner.plan(events: [later, soon, past], now: base, minutesBefore: 2)
        #expect(plan.map(\.event.id) == ["a"])
        #expect(plan.first?.fireAt == at(480))
        #expect(NotificationPlanner.plan(events: [soon], now: base, minutesBefore: 0).isEmpty)
        #expect(plan.first.flatMap { NotificationPlanner.eventID(from: $0.id) } == "a")
        #expect(NotificationPlanner.eventID(from: "other.thing@1") == nil)
    }

    @Test func googleAnswerWithoutEventsIsEmpty() throws {
        let data = Data(#"{"accessRole":"owner","summary":"x","timeZone":"Asia/Jerusalem"}"#.utf8)
        #expect(try GoogleCalendar.parse(data).isEmpty)
    }

    @Test func googleEventMergesWithCalendarApp() throws {
        let data = Data(#"{"events":[{"id":"abc","iCalUID":"ABC@google.com","summary":"סנכרון","status":"confirmed","start":{"dateTime":"2026-12-14T09:30:00+02:00"},"end":{"dateTime":"2026-12-14T10:00:00+02:00"},"hangoutLink":"https://meet.google.com/abc-defg-hij"}]}"#.utf8)
        let google = try GoogleCalendar.parse(data)
        #expect(google.count == 1)
        guard let item = google.first else { return }
        #expect(item.uid == "abc@google.com")
        #expect(item.link?.platform == .meet)
        var same = event("local", "שם אחר", at: item.start.addingTimeInterval(600), minutes: 30); same.uid = "abc@google.com"
        let other = event("other", at: item.start.addingTimeInterval(7200))
        let merged = GoogleCalendar.merge([same, other], google, from: item.start.addingTimeInterval(-day), to: item.start.addingTimeInterval(day))
        #expect(merged.map(\.id) == ["local", "other"])
        #expect(GoogleCalendar.merge([other], google, from: item.start.addingTimeInterval(-day), to: item.start.addingTimeInterval(day)).count == 2)
    }
}
