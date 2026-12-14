import Foundation

/// A real microphone always hears a little noise. Sound that is exactly zero for many seconds means macOS is blocking the recording,
/// usually because the permission was given to an earlier build of the app. Pure rules, fed with every chunk that reaches the pipeline.
public struct DigitalSilenceWatch: Sendable {
    /// Seconds of exact zeros before the warning.
    public static let limit: TimeInterval = 8

    private var zeroSeconds: TimeInterval = 0
    public private(set) var isBlocked = false

    public init() {}

    public enum Change: Sendable, Equatable { case none, blocked, cleared }

    /// `samples` at `rate` per second. Returns a change only when the state flips.
    public mutating func add(_ samples: [Int16], rate: Double) -> Change {
        guard !samples.isEmpty, rate > 0 else { return .none }
        if samples.contains(where: { $0 != 0 }) {
            zeroSeconds = 0
            if isBlocked { isBlocked = false; return .cleared }
            return .none
        }
        zeroSeconds += Double(samples.count) / rate
        if !isBlocked, zeroSeconds >= Self.limit { isBlocked = true; return .blocked }
        return .none
    }

    public static var message: String { tr("The microphone is completely silent. macOS is probably blocking recording for the new version of Meetsmith, and the microphone permission needs to be allowed again.", "מגיע שקט מוחלט מהמיקרופון. כנראה macOS חוסם את ההקלטה לגרסה החדשה של Meetsmith, וצריך לאשר מחדש את הרשאת המיקרופון.") }
}
