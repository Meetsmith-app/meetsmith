import Foundation
import Testing
@testable import MeetsmithCore

/// What went wrong in a real Teams call: an offer lost in the pre-join screen, WebKit's audio process taken for Safari, and a blocked microphone.
@Suite struct LiveMeetingTests {
    private let teams = "com.microsoft.teams2"
    private func sample(_ second: Int, mic: Set<String>, state: VerifiedMeeting.JoinState?, camera: Bool = false, front: String? = nil) -> MeetingSample {
        var value = MeetingSample(now: base.addingTimeInterval(Double(second)))
        value.micBundleIDs = mic; value.cameraOn = camera; value.frontmostBundleID = front
        if let state { value.accessibility = true; value.meetings = [teams: VerifiedMeeting(platform: .teams, meetingID: "x", state: state)] }
        return value
    }

    @Test func offerShowsInWaitingRoomButNothingStartsByItself() {
        var coordinator = MeetingCoordinator(); var shownAt: Int?, starts = 0
        for second in 0...40 {
            let commands = coordinator.tick(sample(second, mic: [teams], state: .waiting, camera: true))
            starts += commands.count
            if case .mic(let app, _)? = coordinator.prompt, shownAt == nil { shownAt = second; #expect(app.name == "Teams") }
        }
        #expect(shownAt == 2 && starts == 0)
        #expect(coordinator.prompt == nil) // gone after 20 seconds
    }

    @Test func offerLeavesWhenTheAppStopsListening() {
        var coordinator = MeetingCoordinator()
        for second in 0...10 { _ = coordinator.tick(sample(second, mic: [teams], state: .waiting)) }
        for second in 11...20 { _ = coordinator.tick(sample(second, mic: [], state: .joined)) }
        #expect(coordinator.prompt == nil)
    }

    @Test func webKitAudioCountsForTheMeetingAppInFront() {
        var coordinator = MeetingCoordinator(); var found: MeetingApp?
        for second in 0...5 {
            _ = coordinator.tick(sample(second, mic: [MeetingApps.webKitAudio], state: nil, front: second == 0 ? teams : "com.apple.finder"))
            if case .mic(let app, _)? = coordinator.prompt { found = app }
        }
        #expect(found?.bundleID == teams) // still Teams after switching to another app
    }

    @Test func webKitAudioWithoutMeetingAppIsSafari() {
        var coordinator = MeetingCoordinator(); var found: MeetingApp?
        for second in 0...5 {
            _ = coordinator.tick(sample(second, mic: [MeetingApps.webKitAudio], state: nil, front: "com.apple.finder"))
            if case .mic(let app, _)? = coordinator.prompt { found = app }
        }
        #expect(found?.bundleID == "com.apple.Safari")
    }

    @Test func exactZerosForEightSecondsMeanBlocked() {
        var watch = DigitalSilenceWatch(); let second = [Int16](repeating: 0, count: 16_000)
        for _ in 0..<7 { let change = watch.add(second, rate: 16_000); #expect(change == .none) }
        let blocked = watch.add(second, rate: 16_000)
        #expect(blocked == .blocked)
        let again = watch.add(second, rate: 16_000)
        #expect(again == .none)
        let cleared = watch.add([0, 3, -2], rate: 16_000)
        #expect(cleared == .cleared)
    }

    @Test func quietRoomIsNotBlocked() {
        var watch = DigitalSilenceWatch(); let hiss = (0..<16_000).map { Int16($0 % 3 - 1) }
        for _ in 0..<30 { let change = watch.add(hiss, rate: 16_000); #expect(change == .none) }
        #expect(!watch.isBlocked)
    }

    @Test func sessionLimitIsRateLimited() {
        #expect(ClaudeCLIEngine.classify("You've hit your session limit · resets 2:10pm (Asia/Jerusalem)") == .rateLimited)
    }
}
