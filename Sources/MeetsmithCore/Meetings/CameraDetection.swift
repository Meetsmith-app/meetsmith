import Foundation

/// Pure rules over a once-a-second "is a camera on" flag. Covers meetings in any app, also ones Meetsmith does not know by name.
/// One offer for each time the camera turns on, so a long call is not interrupted again and again.
public struct CameraActivityDetector: Sendable {
    public static let settleDelay: TimeInterval = 2
    public static let suggestionLifetime: TimeInterval = 30
    /// A camera that goes off and on again within this time (video switched off for a moment) does not bring a new offer.
    public static let cooldown: TimeInterval = 120

    private var since: Date?
    private var shownAt: Date?
    private var offeredThisTime = false
    private var lastOffer: Date?

    public init() {}

    public var isSuggesting: Bool { shownAt != nil }
    public var isCameraOn: Bool { since != nil }

    /// `covered` is true while this meeting already has another offer on screen, a countdown or a recording.
    /// It then counts as offered, so the camera does not bring a second offer for the same call. Returns whether the offer is visible now.
    @discardableResult
    public mutating func tick(cameraOn: Bool, now: Date, enabled: Bool, covered: Bool) -> Bool {
        guard cameraOn else { since = nil; shownAt = nil; offeredThisTime = false; return false }
        if since == nil { since = now }
        if covered { shownAt = nil; offeredThisTime = true; return false }
        if let shown = shownAt {
            if !enabled || now.timeIntervalSince(shown) >= Self.suggestionLifetime { shownAt = nil }
            return shownAt != nil
        }
        guard enabled, !offeredThisTime, let start = since, now.timeIntervalSince(start) >= Self.settleDelay else { return false }
        if let last = lastOffer, now.timeIntervalSince(last) < Self.cooldown { return false }
        offeredThisTime = true; lastOffer = now; shownAt = now
        return true
    }

    /// "Not now", or the offer was used.
    public mutating func dismiss() { shownAt = nil }
}
