import Foundation
import Testing
@testable import MeetsmithCore

@Suite struct MeetingTests {
    @Test func f01_movedEventUpdatesAndOldPromptDisappears() async throws {
        let store = try freshStore(), original = event("e", at: base.addingTimeInterval(540))
        let calendar = FakeCalendar([original]), sync = CalendarSync(source: calendar, store: store)
        #expect(await sync.sync(now: base) == .upToDate(base))
        #expect(PromptScheduler.plan(events: try store.events(from: base, to: base.addingTimeInterval(day)), now: base, enabled: true).count == 1)
        var moved = original; moved.start = base.addingTimeInterval(3 * 3600); moved.end = moved.start.addingTimeInterval(1800)
        calendar.set([moved])
        let later = base.addingTimeInterval(CalendarSync.checkInterval)
        await sync.sync(now: later)
        let events = try store.events(from: base, to: base.addingTimeInterval(day))
        #expect(events == [moved])
        #expect(PromptScheduler.plan(events: events, now: later, enabled: true).isEmpty)
        #expect(CalendarSync.checkInterval <= 600)
        calendar.set([])
        await sync.sync(now: later.addingTimeInterval(600))
        #expect(try store.events(from: base, to: base.addingTimeInterval(day)).isEmpty)
    }

    @Test func f01_offlineKeepsLastEventsAndDeniedIsDisconnected() async throws {
        let store = try freshStore(), calendar = FakeCalendar([event("e", at: base)]), sync = CalendarSync(source: calendar, store: store)
        await sync.sync(now: base)
        calendar.fail(true)
        guard case .stale(let last, _) = await sync.sync(now: base.addingTimeInterval(60)) else { Issue.record("expected stale"); return }
        #expect(last == base)
        #expect(try store.events(from: base, to: base.addingTimeInterval(60)).count == 1)
        #expect(await CalendarSync(source: FakeCalendar([], access: .denied), store: store).sync(now: base) == .disconnected)
    }

    @Test func f02_twentySampleEvents() {
        struct Case { var conference = "", notes = "", location = ""; var platform: Platform?; var id = "" }
        let cases = [
            Case(conference: "https://us02web.zoom.us/j/81234567890?pwd=abc", platform: .zoom, id: "81234567890"),
            Case(notes: "הצטרפות: <a href=\"https://zoom.us/w/99911122233\">כאן</a>", platform: .zoom, id: "99911122233"),
            Case(location: "https://zoom.us/my/Noam.Room", platform: .zoom, id: "noam.room"),
            Case(conference: "https://teams.microsoft.com/l/meetup-join/19%3ameeting_AbC%40thread.v2/0?context=x", platform: .teams, id: "19:meeting_AbC@thread.v2"),
            Case(notes: "https://teams.live.com/meet/9344556677?p=zz", platform: .teams, id: "9344556677"),
            Case(notes: "https://teams.microsoft.com/meet/2233445566", platform: .teams, id: "2233445566"),
            Case(conference: "https://meet.google.com/abc-defg-hij", platform: .meet, id: "abc-defg-hij"),
            Case(location: "Meet: https://meet.google.com/xyz-mnop-qrs?hs=1.", platform: .meet, id: "xyz-mnop-qrs"),
            Case(conference: "https://acme.webex.com/meet/Dana", platform: .webex, id: "dana"),
            Case(notes: "https://acme.webex.com/acme/j.php?MTID=m123abc", platform: .webex, id: "m123abc"),
            Case(conference: "https://pexip.example.com/webapp/?conference=Room1", platform: .pexip, id: "room1"),
            Case(location: "https://join.pexip.me/standup", platform: .pexip, id: "standup"),
            Case(notes: "https://riverside.fm/studio/podcast-7", platform: .riverside, id: "podcast-7"),
            Case(conference: "https://calendly.com/events/11aa-22bb/google_meet", platform: .calendly, id: "11aa-22bb"),
            Case(notes: "https://app.cal.com/video/uid99", platform: .calcom, id: "uid99"),
            Case(notes: "https://eur01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fzoom.us%2Fj%2F12345678901%3Fpwd%3Dq&data=05", platform: .zoom, id: "12345678901"),
            Case(notes: "https://www.google.com/url?q=https://meet.google.com/aaa-bbbb-ccc&sa=D", platform: .meet, id: "aaa-bbbb-ccc"),
            Case(conference: "https://zoom.us/j/11111111111", notes: "https://meet.google.com/aaa-bbbb-ccc", platform: .zoom, id: "11111111111"),
            Case(notes: "סדר יום: https://docs.google.com/document/d/1 וגם https://zoom.us/pricing", location: "חדר 4"),
            Case(location: "קפה ברחוב הרצל"),
        ]
        #expect(cases.count == 20)
        for item in cases {
            let link = MeetingLinkExtractor.extract(conference: item.conference, notes: item.notes, location: item.location)
            #expect(link?.platform == item.platform, "\(item)")
            #expect((link?.meetingID ?? "") == item.id)
        }
        #expect(Set(cases.compactMap(\.platform)) == Set(Platform.allCases))
        #expect(MeetingLinkExtractor.extract(conference: "https://meet.google.com/abc-defg-hij", notes: "", location: "", account: "noam@ours.co.il")?.url == "https://meet.google.com/abc-defg-hij?authuser=noam%40ours.co.il")
        #expect(MeetingLinkExtractor.extract(conference: "https://zoom.us/my/a", notes: "", location: "")?.isPersonalRoom == true)
        #expect(MeetingLinkExtractor.extract(conference: "https://evilzoom.us/j/81234567890", notes: "", location: "") == nil)
    }

    @Test func f03_externalGuestWinsAndHiddenKinds() {
        let soon = base.addingTimeInterval(240)
        var declined = me; declined.response = .declined
        let events = [event("inside", at: soon, guests: [guest("רון", "ron@ours.co.il")]), event("outside", at: soon, location: "https://zoom.us/j/12345678901"),
                      event("holiday", at: soon, allDay: true), event("no", at: soon, mine: declined), event("solo", at: soon, guests: [])]
        let agenda = AgendaPlanner.plan(events: events, now: base, showWithoutGuests: false)
        #expect(agenda.current?.id == "outside")
        #expect(Set(agenda.today.map(\.id)) == ["inside", "outside"])
        #expect(agenda.today.first { $0.id == "outside" }?.canJoin == true)
        #expect(AgendaPlanner.plan(events: events, now: base, showWithoutGuests: true).today.count == 3)
        #expect(AgendaPlanner.plan(events: events, now: base.addingTimeInterval(-120), showWithoutGuests: false).current == nil)
        #expect(AgendaPlanner.plan(events: events, now: base.addingTimeInterval(-400), showWithoutGuests: false).today.allSatisfy { !$0.canJoin })
        #expect(AgendaPlanner.remaining(events[0], now: base) == "בעוד 4 דק׳")
    }

    @Test func f03_tomorrowHiddenOnBusyDay() {
        let morning = Calendar.current.startOfDay(for: base).addingTimeInterval(3600)
        let next = event("t", at: morning.addingTimeInterval(day))
        func today(_ count: Int) -> [CalendarEvent] { (0..<count).map { event("d\($0)", at: morning.addingTimeInterval(Double($0) * 3600 + 60)) } }
        #expect(AgendaPlanner.plan(events: today(8) + [next], now: morning, showWithoutGuests: true).tomorrow.count == 1)
        #expect(AgendaPlanner.plan(events: today(9) + [next], now: morning, showWithoutGuests: true).tomorrow.isEmpty)
    }

    @Test func f06_promptTiming() {
        let meeting = event("e", at: base.addingTimeInterval(180))
        let plan = PromptScheduler.plan(events: [meeting], now: base, enabled: true)
        #expect(PromptScheduler.due(plan, now: base).isEmpty)
        #expect(PromptScheduler.nextWake(plan, now: base) == meeting.start.addingTimeInterval(-58))
        #expect(PromptScheduler.due(plan, now: meeting.start.addingTimeInterval(-58)).count == 1)
        #expect(PromptScheduler.due(plan, now: meeting.start.addingTimeInterval(239)).count == 1)
        #expect(PromptScheduler.due(plan, now: meeting.start.addingTimeInterval(241)).isEmpty)
        #expect(PromptScheduler.plan(events: [meeting], now: base.addingTimeInterval(-900), enabled: true).isEmpty)
    }

    @Test func f06_promptConditions() {
        let start = base.addingTimeInterval(60)
        var declined = me; declined.response = .declined
        let hidden = [event("a", "", at: start), event("b", at: start, minutes: 0), event("c", at: start, guests: []), event("d", at: start, mine: declined), event("f", at: start, allDay: true)]
        #expect(PromptScheduler.plan(events: hidden, now: base, enabled: true).isEmpty)
        let good = event("g", at: start)
        #expect(PromptScheduler.plan(events: [good], now: base, enabled: false).isEmpty)
        #expect(PromptScheduler.plan(events: [good], now: base, enabled: true, recordingEventID: "g").isEmpty)
        let id = PromptScheduler.plan(events: [good], now: base, enabled: true)[0].id
        #expect(PromptScheduler.plan(events: [good], now: base, enabled: true, dismissed: [id]).isEmpty)
    }

    @Test func f07_suggestionWithinFiveSecondsAndCooldown() {
        var detector = MicActivityDetector()
        func tick(_ second: Double, _ ids: Set<String>, muted: Set<String> = [], recording: Bool = false) -> [MicEvent] { detector.tick(bundleIDs: ids, now: base.addingTimeInterval(second), muted: muted, enabled: true, isRecording: recording) }
        var shown: Double?
        for second in 0...5 { if case .suggest(let app)? = tick(Double(second), ["us.zoom.xos"]).first { shown = Double(second); #expect(app.name == "Zoom") } }
        #expect(shown == 2)
        #expect(tick(22, ["us.zoom.xos"]).contains { if case .hideSuggestion = $0 { true } else { false } })
        #expect(tick(60, ["us.zoom.xos"]).isEmpty)
        #expect(tick(123, ["us.zoom.xos"]).contains { if case .suggest = $0 { true } else { false } })
    }

    @Test func f07_shortUseMutedUnknownAndRecordingShowNothing() {
        func run(_ ids: [Set<String>], muted: Set<String> = [], recording: Bool = false) -> Int {
            var detector = MicActivityDetector(), count = 0
            for (second, set) in ids.enumerated() { for item in detector.tick(bundleIDs: set, now: base.addingTimeInterval(Double(second)), muted: muted, enabled: true, isRecording: recording) { if case .suggest = item { count += 1 } } }
            return count
        }
        #expect(run([["us.zoom.xos"], [], [], [], []]) == 0)
        #expect(run(Array(repeating: ["us.zoom.xos"], count: 8), muted: ["us.zoom.xos"]) == 0)
        #expect(run(Array(repeating: ["com.example.recorder"], count: 8)) == 0)
        #expect(run(Array(repeating: ["us.zoom.xos"], count: 8), recording: true) == 0)
        #expect(run(Array(repeating: ["us.zoom.xos", "com.tinyspeck.slackmacgap"], count: 8)) == 1)
        #expect(MeetingApps.app(forProcess: "com.google.Chrome.helper")?.name == "Chrome")
        #expect(MeetingApps.app(forProcess: "com.google.Chrome.canary.helper")?.name == "Chrome Canary")
        #expect(MeetingApps.known.count >= 41)
    }

    @Test func f07_callReleaseAndReturnWhileRecording() {
        var detector = MicActivityDetector()
        func tick(_ second: Double, _ ids: Set<String>) -> [MicEvent] { detector.tick(bundleIDs: ids, now: base.addingTimeInterval(second), muted: [], enabled: true, isRecording: true) }
        _ = tick(0, ["us.zoom.xos"])
        #expect(tick(10, []).map { if case .released = $0 { "r" } else { "x" } } == ["r"])
        #expect(tick(40, ["us.zoom.xos"]).map { if case .returned = $0 { "b" } else { "x" } } == ["b"])
    }

    @Test func f08_waitingRoomIsNotJoined() throws {
        let teams = try #require(MeetingApps.app(forProcess: "com.microsoft.teams2"))
        let waiting = MeetingVerifier.verify(app: teams, windows: [WindowSnapshot(title: "תכנון | Microsoft Teams", labels: ["Someone will let you in shortly", "Leave", "Mute mic"])])
        #expect(waiting?.state == .waiting)
        var machine = AutoStartMachine()
        for second in 0...60 {
            let started = machine.tick(meeting: waiting, appBundleID: teams.bundleID, enabled: true, accessibility: true, isRecording: false, now: base.addingTimeInterval(Double(second)))
            #expect(!started)
        }
        let inside = MeetingVerifier.verify(app: teams, windows: [WindowSnapshot(title: "תכנון", labels: ["Leave (⌘⇧H)", "Unmute mic (⌘⇧M)", "https://docs.example.com/plan"])])
        #expect(inside?.state == .joined)
        #expect(inside?.isMuted == true)
        #expect(inside?.links == ["https://docs.example.com/plan"])
    }

    @Test func f08_browserNeedsMeetingAddress() throws {
        let chrome = try #require(MeetingApps.app(forProcess: "com.google.Chrome"))
        #expect(MeetingVerifier.verify(app: chrome, windows: [WindowSnapshot(title: "חדשות", url: "https://news.example.com", labels: ["Leave"])]) == nil)
        let meet = MeetingVerifier.verify(app: chrome, windows: [WindowSnapshot(title: "Meet", url: "https://meet.google.com/abc-defg-hij", labels: ["יציאה מהשיחה", "כיבוי המיקרופון"])])
        #expect(meet == VerifiedMeeting(platform: .meet, meetingID: "abc-defg-hij", state: .joined, isMuted: false, windowTitle: "Meet"))
        #expect(MeetingVerifier.verify(app: chrome, windows: [WindowSnapshot(title: "Meet", url: "https://meet.google.com/abc-defg-hij", labels: ["he said leave it for now, then end of story"])])?.state == .unknown)
        #expect(MeetingVerifier.timeout(for: chrome) == 6)
        let zoom = try #require(MeetingApps.app(forProcess: "us.zoom.xos"))
        #expect(MeetingVerifier.timeout(for: zoom) == 10)
    }

    @Test func f09_openLinkPicksTheEvent() {
        let first = event("a", at: base, location: "https://zoom.us/j/11111111111"), second = event("b", at: base, location: "https://meet.google.com/abc-defg-hij")
        let open = VerifiedMeeting(platform: .meet, meetingID: "ABC-DEFG-HIJ", state: .joined)
        #expect(EventMatcher.match(open, events: [first, second], now: base.addingTimeInterval(60))?.id == "b")
        #expect(EventMatcher.match(nil, events: [first, second], now: base) == nil) // a tie by time is no answer
        #expect(EventMatcher.exact(platform: .zoom, meetingID: "11111111111", events: [first, event("c", at: base, location: "https://zoom.us/j/11111111111")], now: base) == nil)
        #expect(EventMatcher.match(open, events: [second], now: base.addingTimeInterval(2 * 3600 + 1)) == nil)
        #expect(EventMatcher.match(VerifiedMeeting(platform: .zoom, meetingID: "99999999999", state: .joined), events: [first], now: base) == nil)
    }

    @Test func f09_timeWindow() {
        let item = event("a", at: base)
        #expect(EventMatcher.byTime(events: [item], now: base.addingTimeInterval(-90)) != nil)
        #expect(EventMatcher.byTime(events: [item], now: base.addingTimeInterval(-91)) == nil)
        #expect(EventMatcher.byTime(events: [item], now: base.addingTimeInterval(900)) != nil)
        #expect(EventMatcher.byTime(events: [item], now: base.addingTimeInterval(901)) == nil)
    }

    @Test func f10_cancelAtNineteenSeconds() {
        let joined = VerifiedMeeting(platform: .zoom, meetingID: "1", state: .joined)
        var machine = AutoStartMachine()
        func tick(_ second: Double, _ meeting: VerifiedMeeting? = joined, access: Bool = true, enabled: Bool = true) -> Bool { machine.tick(meeting: meeting, appBundleID: "z", enabled: enabled, accessibility: access, isRecording: false, now: base.addingTimeInterval(second)) }
        for second in 0..<19 { #expect(!tick(Double(second))) }
        #expect(machine.secondsLeft(now: base.addingTimeInterval(19)) == 1)
        machine.cancel()
        for second in 19..<100 { #expect(!tick(Double(second))) }
        machine = AutoStartMachine()
        #expect((0...20).map { tick(Double($0)) }.filter { $0 }.count == 1)
        machine = AutoStartMachine()
        for second in 0...60 { #expect(!tick(Double(second), access: false)); #expect(!tick(Double(second), VerifiedMeeting(state: .unknown))); #expect(!tick(Double(second), enabled: false)) }
        #expect(AppSettings().autoStart == false)
    }

    @Test func f14_leaveNearEndStopsAtOnce() {
        var machine = AutoStopMachine(startedAt: base)
        let now = base.addingTimeInterval(3480), end = base.addingTimeInterval(3600)
        machine.heardSpeech(at: now)
        machine.callReleased(at: now)
        #expect(machine.tick(now: now, eventEnd: end, systemSpeech: 600) == .stop(.callEnded))
        var early = AutoStopMachine(startedAt: base)
        early.heardSpeech(at: now); early.callReleased(at: now)
        #expect(early.tick(now: now, eventEnd: end, systemSpeech: 100) == .none) // under three minutes of the other side
    }

    @Test func f14_leaveMidMeetingStopsAfterFourSeconds() {
        var machine = AutoStopMachine(startedAt: base)
        let drop = base.addingTimeInterval(1740), end = base.addingTimeInterval(3600) // 31 minutes early
        func after(_ seconds: Double) -> AutoStopAction { machine.tick(now: drop.addingTimeInterval(seconds), eventEnd: end, systemSpeech: 600) }
        machine.heardSpeech(at: drop); machine.callReleased(at: drop)
        #expect(after(0) == .none && after(3) == .none)
        machine.callReturned() // a headset change reopens the microphone at once
        #expect(after(30) == .none)
        machine.callReleased(at: drop.addingTimeInterval(40))
        #expect(after(43) == .none && after(44) == .stop(.callEnded))
    }

    @Test func f14_silence() {
        var machine = AutoStopMachine(startedAt: base)
        func at(_ minutes: Double) -> AutoStopAction { machine.tick(now: base.addingTimeInterval(minutes * 60), eventEnd: nil, systemSpeech: 0) }
        #expect(at(6.9) == .none); #expect(at(7) == .warnSilence); #expect(at(8) == .none)
        machine.heardSpeech(at: base.addingTimeInterval(500))
        #expect(at(8.5) == .clearWarning)
        #expect(at(18.5) == .stop(.silence))
    }

    @Test func f13_resumeWithinAnHour() throws {
        var note = Note(started: base, ended: base.addingTimeInterval(600), event: event("e", at: base), meetingKey: "zoom:1")
        #expect(ResumeRule.noteToResume(notes: [note], eventID: "e", meetingKey: nil, now: base.addingTimeInterval(900))?.id == note.id)
        #expect(ResumeRule.noteToResume(notes: [note], eventID: nil, meetingKey: "zoom:1", now: base.addingTimeInterval(900))?.id == note.id)
        #expect(ResumeRule.noteToResume(notes: [note], eventID: "other", meetingKey: nil, now: base.addingTimeInterval(900)) == nil)
        #expect(!ResumeRule.canResume(note, now: base.addingTimeInterval(600 + 3601)))
        note.ended = nil
        #expect(!ResumeRule.canResume(note, now: base))
    }
}
