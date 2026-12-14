import Foundation

/// 16 kHz mono samples. `time` is seconds on the recording clock, counted from the start of this recording leg.
public struct AudioChunk: Sendable, Equatable {
    public static let rate = 16_000.0
    public var time: Double
    public var samples: [Int16]
    public init(time: Double, samples: [Int16]) { self.time = time; self.samples = samples }
    public var duration: Double { Double(samples.count) / Self.rate }
    public var level: Double {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)).squareRoot() / 32768
    }
    public var silenced: AudioChunk { AudioChunk(time: time, samples: [Int16](repeating: 0, count: samples.count)) }
}

public struct SpokenWord: Sendable, Equatable {
    public var text: String, start: Double, end: Double
    public init(_ text: String, _ start: Double, _ end: Double) { self.text = text; self.start = start; self.end = end }
}

public struct SpeechResult: Sendable, Equatable {
    public var words: [SpokenWord]
    public var isFinal: Bool
    public init(words: [SpokenWord], isFinal: Bool) { self.words = words; self.isFinal = isFinal }
    public var text: String { words.map(\.text).joined(separator: " ") }
}

public enum SpeechError: Error, LocalizedError, Sendable, Equatable {
    case localeUnavailable(String), noModel, stalled, failed(String)
    public var errorDescription: String? {
        switch self {
        case .localeUnavailable(let id): tr("This Mac has no transcription for the language \(id)", "אין במחשב תמלול לשפה \(id)")
        case .noModel: tr("The transcription model isn't installed yet. You can install it in System Settings, under Keyboard and Dictation.", "מודל התמלול עדיין לא הותקן. אפשר להתקין אותו בהגדרות המערכת, תחת מקלדת והכתבה.")
        case .stalled: tr("The transcription engine stopped responding", "מנוע התמלול הפסיק לענות")
        case .failed(let reason): tr("Transcription failed: \(reason)", "התמלול נכשל: \(reason)")
        }
    }
}

/// One running recogniser. Result times are seconds of fed audio.
public protocol SpeechSession: Sendable {
    var results: AsyncThrowingStream<SpeechResult, any Error> { get }
    func feed(_ samples: [Int16])
    /// Returns when every fed sample has a final result.
    func finish() async throws
    func cancel() async
}

public protocol SpeechEngine: Sendable { func makeSession(locale: String, hints: [String]) async throws -> any SpeechSession }

public enum SegmentSplitter {
    public static let pause = 0.8
    public static let longest = 18.0

    /// The recogniser gives little punctuation, so pauses end a segment. Very long speech is cut at its longest inner pause.
    public static func split(_ words: [SpokenWord]) -> [[SpokenWord]] {
        var groups: [[SpokenWord]] = []
        for word in words where !word.text.isEmpty {
            if let last = groups.last?.last, word.start - last.end < pause, !last.text.hasSuffix("."), !last.text.hasSuffix("?") { groups[groups.count - 1].append(word) } else { groups.append([word]) }
        }
        return groups.flatMap(shorten)
    }

    private static func shorten(_ group: [SpokenWord]) -> [[SpokenWord]] {
        guard let first = group.first, let last = group.last, last.end - first.start > longest, group.count >= 8 else { return [group] }
        let inner = 3..<(group.count - 3)
        guard let cut = inner.max(by: { group[$0].start - group[$0 - 1].end < group[$1].start - group[$1 - 1].end }) else { return [group] }
        // Equal pauses would cut at the edge; the middle reads better.
        let best = group[cut].start - group[cut - 1].end > 0.15 ? cut : group.count / 2
        return shorten(Array(group[..<best])) + shorten(Array(group[best...]))
    }
}

/// Without headphones the microphone also hears the other side; those segments must not appear twice.
public enum EchoFilter {
    public static func isEcho(mic: Segment, of system: Segment) -> Bool {
        guard mic.channel == .me, system.channel == .others, mic.start < system.end + 1.5, system.start < mic.end + 1.5 else { return false }
        let heard = HebrewText.tokens(mic.text), original = HebrewText.tokens(system.text)
        guard heard.count >= 3 else { return heard == original && !heard.isEmpty }
        return similarity(heard, original) >= 0.75
    }

    /// Share of the first list that appears, in order, inside the second.
    static func similarity(_ a: [String], _ b: [String]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var row = [Int](repeating: 0, count: b.count + 1)
        for word in a {
            var diagonal = 0
            for (index, other) in b.enumerated() {
                let above = row[index + 1]
                row[index + 1] = word == other ? diagonal + 1 : max(above, row[index])
                diagonal = above
            }
        }
        return Double(row[b.count]) / Double(a.count)
    }
}
