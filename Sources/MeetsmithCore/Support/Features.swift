import Foundation

/// The app's main capabilities, named in one place so each one can be checked before it runs.
public enum Feature: String, CaseIterable, Sendable {
    case recording, summaries, chat, briefs, followUps, documents, dictation, automations, export, mailContext
}

/// Decides which capabilities are available and how much of each. Builds can supply their own policy.
public protocol FeaturePolicy: Sendable {
    func allows(_ feature: Feature) -> Bool
    /// The most uses of a feature in a period, or nil for no limit.
    func limit(_ feature: Feature) -> Int?
}

/// Everything available, with no limits. The default.
public struct OpenPolicy: FeaturePolicy {
    public init() {}
    public func allows(_ feature: Feature) -> Bool { true }
    public func limit(_ feature: Feature) -> Int? { nil }
}

public enum Features {
    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var policy: any FeaturePolicy = OpenPolicy()
    }
    private static let box = Box()
    public static var policy: any FeaturePolicy {
        get { box.lock.withLock { box.policy } }
        set { box.lock.withLock { box.policy = newValue } }
    }
    public static func allows(_ feature: Feature) -> Bool { policy.allows(feature) }
    /// Shown when a feature is not available in this build.
    public static var unavailableText: String { tr("This feature isn't available in this build.", "האפשרות הזו לא זמינה בגרסה הזו.") }
}
