import Foundation

/// Names the meeting app showed as speaking, by time in the note, so that each sentence from the system channel gets the name shown while it was said.
public struct SpeakerTimeline: Sendable {
    /// A name stays valid this long after it was read, because the meeting app's windows are read only every few seconds.
    public static let hold: TimeInterval = 6
    private var readings: [(time: Double, name: String)] = []

    public init() {}

    public mutating func add(_ name: String, at time: Double) {
        if let last = readings.last, last.time > time { return }
        readings.append((time, name))
        if readings.count > 4000 { readings.removeFirst(1000) }
    }

    /// The name read most often from a little before the sentence to its end. Nil when nothing was read near it.
    public func speaker(from start: Double, to end: Double) -> String? {
        let near = readings.filter { $0.time >= start - Self.hold && $0.time <= end + 1 }
        guard !near.isEmpty else { return nil }
        var counts: [String: Int] = [:]
        for reading in near { counts[reading.name, default: 0] += 1 }
        let best = counts.values.max() ?? 0
        // On a tie the later reading wins: it was closer to the words.
        return near.reversed().first { counts[$0.name] == best }?.name
    }
}

/// Turns the name on a meeting tile ("Maya Stone (Guest)", "maya.stone@x.com") into the invitee's name from the calendar.
public enum AttendeeMatcher {
    /// Nil when the name is the user's own. Otherwise the invitee who matches, or the tile name itself, cleaned.
    public static func name(for tile: String, attendees: [Attendee], myName: String) -> String? {
        let cleaned = clean(tile)
        guard !cleaned.isEmpty else { return nil }
        let words = tokens(cleaned)
        let mine = tokens(myName)
        if !mine.isEmpty, overlap(words, mine) >= min(2, mine.count) || Set(words).isSubset(of: mine) { return nil }
        if attendees.contains(where: { $0.isSelf && matches(words, $0) }) { return nil }
        let others = attendees.filter { !$0.isSelf }
        let found = others.filter { matches(words, $0) }
        if found.count == 1 { return found[0].displayName }
        // Only a first name on the tile: take it when one invitee has it.
        if let first = words.first {
            let byFirst = others.filter { tokens($0.name).first == first || tokens(localPart($0.email)).first == first }
            if byFirst.count == 1 { return byFirst[0].displayName }
        }
        return cleaned
    }

    static func matches(_ words: [String], _ attendee: Attendee) -> Bool {
        guard !words.isEmpty else { return false }
        if words.joined(separator: " ") == attendee.email.lowercased() { return true }
        let candidates = [tokens(attendee.name), tokens(localPart(attendee.email))].filter { !$0.isEmpty }
        return candidates.contains { overlap(words, $0) >= min(2, $0.count, words.count) }
    }

    /// Drops "(Guest)", "(אורח)", "(Host)", ", speaking" and the like.
    static func clean(_ text: String) -> String {
        var value = text.replacingOccurrences(of: #"\([^)]*\)"#, with: "", options: .regularExpression)
        for tail in [", speaking", " is speaking", " is talking", ", מדבר", ", מדברת", " מדבר", " מדברת", " מדבר/ת"] where value.lowercased().hasSuffix(tail) { value = String(value.dropLast(tail.count)) }
        return value.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    static func tokens(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count > 1 }
    }
    static func localPart(_ email: String) -> String { String(email.split(separator: "@").first ?? "") }
    static func overlap(_ a: [String], _ b: [String]) -> Int { Set(a).intersection(b).count }
}
