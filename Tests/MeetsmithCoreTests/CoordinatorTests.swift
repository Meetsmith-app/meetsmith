import AVFoundation
import Foundation
import Testing
@testable import MeetsmithCore

@Suite struct CoordinatorTests {
    private func sample(_ second: Double, mic: Set<String> = [], events: [CalendarEvent] = [], change: (inout MeetingSample) -> Void = { _ in }) -> MeetingSample {
        var value = MeetingSample(now: base.addingTimeInterval(second)); value.micBundleIDs = mic; value.events = events; change(&value); return value
    }

    @Test func f06_oneSecondLoopShowsPromptOnTime() {
        var coordinator = MeetingCoordinator(); let meeting = event("e", at: base.addingTimeInterval(180)); var shown: Double?, hidden: Double?
        for second in 0...500 {
            _ = coordinator.tick(sample(Double(second), events: [meeting]))
            if coordinator.prompt != nil, shown == nil { shown = Double(second) }
            if coordinator.prompt == nil, shown != nil, hidden == nil { hidden = Double(second) }
        }
        #expect(shown.map { abs($0 - 122) <= 2 } == true && hidden == 420)
    }

    @Test func f06_movedOrRecordedEventHasNoPrompt() {
        var coordinator = MeetingCoordinator(); let soon = event("e", at: base.addingTimeInterval(30))
        _ = coordinator.tick(sample(0, events: [soon]))
        #expect(coordinator.prompt != nil)
        _ = coordinator.tick(sample(1, events: [event("e", at: base.addingTimeInterval(3000))]))
        #expect(coordinator.prompt == nil)
        _ = coordinator.tick(sample(2, events: [soon]) )
        _ = coordinator.tick(sample(3, events: [soon]) { $0.recording = RecordingFacts(eventID: "e") })
        #expect(coordinator.prompt == nil)
        _ = coordinator.tick(sample(4, events: [soon]))
        #expect(coordinator.prompt == nil) // stopped early: do not ask again about the same meeting
    }

    @Test func f07_f37_zoomWithoutCalendarOrAccessibility() {
        var coordinator = MeetingCoordinator(); var shown: Double?
        for second in 0...5 { _ = coordinator.tick(sample(Double(second), mic: ["us.zoom.xos"])); if case .mic(let app, nil)? = coordinator.prompt, shown == nil { shown = Double(second); #expect(app.name == "Zoom") } }
        #expect((shown ?? 99) <= 5)
        coordinator.dismissPrompt()
        for second in 6...60 { _ = coordinator.tick(sample(Double(second), mic: ["us.zoom.xos"])); #expect(coordinator.prompt == nil) }
    }

    @Test func f07_offerCarriesEventName() {
        var coordinator = MeetingCoordinator(); let item = event("e", "שבועית", at: base.addingTimeInterval(-300))
        for second in 0...3 { _ = coordinator.tick(sample(Double(second), mic: ["us.zoom.xos"], events: [item])) }
        guard case .mic(_, let found)? = coordinator.prompt else { Issue.record("no offer"); return }
        #expect(found?.title == "שבועית")
    }

    @Test func f08_f10_waitingThenCountdownThenStart() {
        var coordinator = MeetingCoordinator(), starts = 0, sawCountdown = false
        func run(_ range: ClosedRange<Int>, _ state: VerifiedMeeting.JoinState) {
            for second in range {
                let commands = coordinator.tick(sample(Double(second), mic: ["com.microsoft.teams2"]) { $0.accessibility = true; $0.settings.autoStart = true; $0.meetings = ["com.microsoft.teams2": VerifiedMeeting(platform: .teams, meetingID: "x", state: state)] })
                starts += commands.filter { if case .start = $0 { true } else { false } }.count
                if case .countdown = coordinator.prompt { sawCountdown = true }
            }
        }
        run(0...40, .waiting); #expect(starts == 0 && !sawCountdown && coordinator.prompt == nil)
        run(41...70, .joined); #expect(starts == 1 && sawCountdown)
    }

    @Test func f10_cancelFromThePanel() {
        var coordinator = MeetingCoordinator()
        for second in 0...90 {
            let commands = coordinator.tick(sample(Double(second), mic: ["us.zoom.xos"]) { $0.accessibility = true; $0.settings.autoStart = true; $0.meetings = ["us.zoom.xos": VerifiedMeeting(platform: .zoom, state: .joined)] })
            #expect(commands.isEmpty)
            if second == 19 { coordinator.dismissPrompt() }
        }
    }

    @Test func f14_callEndStopsOnlyWhenNoOtherMeetingApp() {
        func stops(remaining: Set<String>) -> Bool {
            var coordinator = MeetingCoordinator(); var stopped = false
            for second in 0...20 {
                let mic: Set<String> = second < 10 ? ["us.zoom.xos", "com.tinyspeck.slackmacgap"] : remaining
                stopped = coordinator.tick(sample(Double(second), mic: mic) { $0.recording = RecordingFacts(eventEnd: base.addingTimeInterval(120), lastSpeech: $0.now, systemSpeech: 999) }).contains(.stop(.callEnded)) || stopped
            }
            return stopped
        }
        #expect(stops(remaining: []) && !stops(remaining: ["com.tinyspeck.slackmacgap"]))
    }

    @Test func f14_returnWithinAMinuteContinuesTheSameNote() {
        func run(backAfter: Int) -> [MeetingCommand] {
            var coordinator = MeetingCoordinator(); var recording = true, all: [MeetingCommand] = []
            for second in 0...200 {
                let mic: Set<String> = second < 20 || second >= 20 + backAfter ? ["us.zoom.xos"] : []
                let now = coordinator.tick(sample(Double(second), mic: mic) { if recording { $0.recording = RecordingFacts(lastSpeech: $0.now, systemSpeech: 999) } })
                all += now
                if now.contains(.stop(.callEnded)) { recording = false }
                if case .resume? = now.first { recording = true }
            }
            return all
        }
        let back = run(backAfter: 40)
        #expect(back.count == 2 && back.first == .stop(.callEnded)); if case .resume(let app)? = back.last { #expect(app.name == "Zoom") } else { Issue.record("not resumed") }
        #expect(run(backAfter: 90) == [.stop(.callEnded)]) // later than that the user is asked again
    }

    @Test func f14_switchMeetingWhenEnabled() {
        func run(_ enabled: Bool) -> [MeetingCommand] {
            var coordinator = MeetingCoordinator()
            return (0...3).flatMap { second in coordinator.tick(sample(Double(second), mic: ["us.zoom.xos"]) { $0.settings.switchMeetings = enabled; $0.recording = RecordingFacts(meetingKey: "zoom:1", lastSpeech: $0.now); $0.meetings = ["us.zoom.xos": VerifiedMeeting(platform: .zoom, meetingID: "2", state: .joined)] }) }
        }
        #expect(run(true).first == .stop(.switchedMeeting) && run(false).isEmpty)
        #expect(!AppSettings().switchMeetings)
    }

    @Test func f11_resamplerKeepsDurationAndTone() throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)), resampler = try #require(Resampler(from: format))
        var out: [Int16] = []
        for block in 0..<100 {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480)); buffer.frameLength = 480
            for frame in 0..<480 { let value = Float(sin(2 * Double.pi * 440 * Double(block * 480 + frame) / 48_000) * 0.5); buffer.floatChannelData?[0][frame] = value; buffer.floatChannelData?[1][frame] = value }
            out += resampler.convert(buffer)
        }
        #expect(abs(out.count - 16_000) < 200)
        let crossings = zip(out, out.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
        #expect(abs(crossings - 880) < 20 && (out.max() ?? 0) > 12_000)
    }
}
