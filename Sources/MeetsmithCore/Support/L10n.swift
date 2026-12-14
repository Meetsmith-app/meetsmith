import Foundation

/// The language of the interface, the prompts and the default summary language.
public enum AppLanguage: String, Codable, Sendable, CaseIterable {
    case english, hebrew

    /// Each language is named in itself, so anyone can find their own.
    public var label: String { switch self { case .english: "English"; case .hebrew: "עברית" } }
    public var isRightToLeft: Bool { self == .hebrew }
    public var code: String { switch self { case .english: "en"; case .hebrew: "he" } }
    public var locale: Locale { Locale(identifier: self == .hebrew ? "he_IL" : "en_US") }
    /// The language name the summarizer is asked to write in, in the interface's own language.
    public var summaryName: String { switch self { case .english: "English"; case .hebrew: "עברית" } }
    /// The speech locale to start with.
    public var speechLocale: String { self == .hebrew ? "he_IL" : "en_US" }

    /// The best match for the Mac's own preferred languages, used on first launch.
    public static var preferred: AppLanguage {
        Locale.preferredLanguages.first?.hasPrefix("he") == true ? .hebrew : .english
    }
}

/// The current interface language. Set once at launch and whenever the user changes it in Settings.
public enum L10n {
    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var language = L10n.forced ?? .english
    }

    /// MEETSMITH_LANGUAGE=he or en fixes the language for a run: for screenshots, and for the tests, whose fixtures are Hebrew meetings.
    public static var forced: AppLanguage? {
        guard let value = ProcessInfo.processInfo.environment["MEETSMITH_LANGUAGE"]?.lowercased(), !value.isEmpty else { return nil }
        return value.hasPrefix("he") ? .hebrew : .english
    }
    private static let box = Box()

    public static var language: AppLanguage {
        get { box.lock.withLock { box.language } }
        set { box.lock.withLock { box.language = newValue } }
    }
    public static var isHebrew: Bool { language == .hebrew }
    public static var locale: Locale { language.locale }
}

/// Picks the English or the Hebrew text for the current interface language.
@inline(__always)
public func tr(_ english: String, _ hebrew: String) -> String { L10n.isHebrew ? hebrew : english }
