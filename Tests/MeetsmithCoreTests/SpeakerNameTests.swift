import Foundation
import Testing
@testable import MeetsmithCore

/// Who said what on the system channel: names on meeting tiles, matched to the invitees.
@Suite struct SpeakerNameTests {
    private let invitees = [Attendee(name: "Maya Stone", email: "maya.stone@example.net"), Attendee(name: "", email: "guest@example.org"),
                            Attendee(name: "Alex Morgan", email: "alex@example.com", isSelf: true)]

    @Test func tileNameBecomesInviteeName() {
        #expect(AttendeeMatcher.name(for: "Maya Stone (Guest)", attendees: invitees, myName: "Alex Morgan") == "Maya Stone")
        #expect(AttendeeMatcher.name(for: "maya stone, speaking", attendees: invitees, myName: "Alex Morgan") == "Maya Stone")
        #expect(AttendeeMatcher.name(for: "Maya", attendees: invitees, myName: "Alex Morgan") == "Maya Stone")
        #expect(AttendeeMatcher.name(for: "guest@example.org", attendees: invitees, myName: "Alex Morgan") == "guest@example.org")
    }

    @Test func ownNameIsLeftOut() {
        #expect(AttendeeMatcher.name(for: "Alex Morgan", attendees: invitees, myName: "Alex Morgan") == nil)
        #expect(AttendeeMatcher.name(for: "Alex", attendees: invitees, myName: "Alex Morgan") == nil)
    }

    @Test func unknownTileKeepsItsName() {
        #expect(AttendeeMatcher.name(for: "Dana Levi", attendees: invitees, myName: "Alex Morgan") == "Dana Levi")
    }

    @Test func timelineGivesTheNameShownDuringTheSentence() {
        var timeline = SpeakerTimeline()
        timeline.add("Maya Stone", at: 10); timeline.add("Maya Stone", at: 12); timeline.add("Dana Levi", at: 30)
        #expect(timeline.speaker(from: 11, to: 15) == "Maya Stone")
        #expect(timeline.speaker(from: 31, to: 34) == "Dana Levi")
        #expect(timeline.speaker(from: 60, to: 64) == nil)
    }

    @Test func speakingMarksInTileLabels() {
        #expect(MeetingVerifier.speaker(in: ["Mute", "Maya Stone, speaking"]) == "Maya Stone")
        #expect(MeetingVerifier.speaker(in: ["Talking: Maya Stone, Dana"]) == "Maya Stone")
        let labels = MeetingVerifier.speakingLabels([WindowSnapshot(title: "x", labels: ["Maya Stone is speaking", "Leave"])])
        #expect(labels == ["Maya Stone is speaking"])
    }
}
