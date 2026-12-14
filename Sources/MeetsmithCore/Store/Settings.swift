import Foundation

public enum Retention: String, Codable, Sendable, CaseIterable {
    case off, day, week, month, threeMonths, sixMonths, year
    public var seconds: Double? {
        let days: Double? = switch self { case .off: nil; case .day: 1; case .week: 7; case .month: 30; case .threeMonths: 91; case .sixMonths: 182; case .year: 365 }
        return days.map { $0 * 86400 }
    }
    public var label: String {
        switch self {
        case .off: tr("Never", "לעולם לא"); case .day: tr("After a day", "אחרי יום"); case .week: tr("After a week", "אחרי שבוע"); case .month: tr("After a month", "אחרי חודש")
        case .threeMonths: tr("After 3 months", "אחרי 3 חודשים"); case .sixMonths: tr("After 6 months", "אחרי חצי שנה"); case .year: tr("After a year", "אחרי שנה")
        }
    }
}

public struct Profile: Codable, Sendable, Equatable {
    public var name = ""
    public var role = ""
    public var company = ""
    public var companyDescription = ""
    public init() {}
}

public enum AppearanceChoice: String, Codable, Sendable, CaseIterable {
    case system, light, dark
    public var label: String { switch self { case .system: tr("Match system", "לפי המערכת"); case .light: tr("Light", "בהיר"); case .dark: tr("Dark", "כהה") } }
}

public enum EngineChoice: String, Codable, Sendable, CaseIterable {
    case claudeCLI, anthropicAPI, geminiCLI, geminiAPI, codexCLI, openAIAPI
    public var label: String {
        switch self {
        case .claudeCLI: tr("Claude subscription, through Claude Code", "מנוי Claude, דרך Claude Code")
        case .anthropicAPI: tr("Anthropic API key", "מפתח API של Anthropic")
        case .geminiCLI: tr("Google account, through Gemini CLI", "חשבון Google, דרך Gemini CLI")
        case .geminiAPI: tr("Gemini API key", "מפתח API של Gemini")
        case .codexCLI: tr("ChatGPT subscription, through Codex CLI", "מנוי ChatGPT, דרך Codex CLI")
        case .openAIAPI: tr("OpenAI API key", "מפתח API של OpenAI")
        }
    }
    /// Signs in through a command-line tool the user already has, instead of a key.
    public var isCommand: Bool { [.claudeCLI, .geminiCLI, .codexCLI].contains(self) }
    /// The command a CLI choice runs, and the install line shown in Settings.
    public var command: String? { switch self { case .claudeCLI: "claude"; case .geminiCLI: "gemini"; case .codexCLI: "codex"; default: nil } }
    public var installHint: String? {
        switch self {
        case .claudeCLI: "npm install -g @anthropic-ai/claude-code"
        case .geminiCLI: "npm install -g @google/gemini-cli"
        case .codexCLI: "npm install -g @openai/codex"
        default: nil
        }
    }
    /// Where an API choice keeps its key in the Keychain.
    public var keyName: String? { switch self { case .anthropicAPI: "anthropic-api-key"; case .geminiAPI: "gemini-api-key"; case .openAIAPI: "openai-api-key"; default: nil } }
    /// Empty means the tool's own default model.
    public var defaultModel: String {
        switch self {
        case .claudeCLI, .anthropicAPI: "sonnet"
        case .geminiAPI: "gemini-flash-latest"
        case .openAIAPI: "gpt-5"
        case .geminiCLI, .codexCLI: ""
        }
    }
}

/// The language summaries and documents are written in.
public enum SummaryLanguage: String, Codable, Sendable, CaseIterable {
    case english = "en", hebrew = "he", spoken
    public var label: String { switch self { case .english: tr("English", "אנגלית"); case .hebrew: tr("Hebrew", "עברית"); case .spoken: tr("The language that was spoken", "השפה שבה דיברו") } }
    /// How a prompt names it, in the prompt's own language.
    public var promptName: String { switch self { case .english: tr("English", "אנגלית"); case .hebrew: tr("Hebrew", "עברית"); case .spoken: tr("the language that was spoken in the meeting", "השפה שבה דיברו בפגישה") } }
    /// Older settings kept the name itself.
    static func reading(_ stored: String) -> SummaryLanguage {
        if let known = SummaryLanguage(rawValue: stored) { return known }
        switch stored { case "עברית", "Hebrew": return .hebrew; case "השפה שבה דיברו", "The language that was spoken": return .spoken; default: return .english }
    }
}

public enum DictationStyle: String, Codable, Sendable, CaseIterable {
    case asSpoken, noFinalPeriod, plain
    public var label: String { switch self { case .asSpoken: tr("Full punctuation", "פיסוק מלא"); case .noFinalPeriod: tr("No final period", "בלי נקודה בסוף"); case .plain: tr("No punctuation", "בלי סימני פיסוק") } }
}

public struct HotKey: Codable, Sendable, Equatable {
    public var keyCode: UInt32
    /// Carbon modifier mask.
    public var modifiers: UInt32
    public var display: String
    public init(keyCode: UInt32, modifiers: UInt32, display: String) { self.keyCode = keyCode; self.modifiers = modifiers; self.display = display }
}

/// Every user choice. Unknown or missing keys fall back to defaults, so old files keep loading.
public struct AppSettings: Codable, Sendable, Equatable {
    public var didOnboard = false
    /// The app's own language. Hebrew lays the whole window out right to left.
    public var language = AppLanguage.english
    public var profile = Profile()
    public var appearance = AppearanceChoice.system
    public var excludedCalendarIDs: Set<String> = []
    public var showInMenuBar = true
    public var showEventsWithoutGuests = false
    public var calendarPrompts = true
    public var micPrompts = true
    /// Offer to record when any app turns a camera on.
    public var cameraPrompts = true
    /// A system notification this many minutes before a meeting from the calendar. 0 means none.
    public var notifyMinutesBefore = 2
    /// Also read the main Google calendar through the user's Claude account, for when Google is not added to the Calendar app.
    public var googleCalendarViaClaude = false
    public var mutedBundleIDs: Set<String> = []
    public var verifyWithAccessibility = false
    public var autoStart = false
    public var autoStop = true
    public var switchMeetings = false
    public var transcriptLocale = "en_US"
    public var summaryLanguage = SummaryLanguage.english
    public var echoCancellation = false
    public var retention = Retention.month
    public var retentionActivatedAt: Date?
    public var launchAtLogin = false
    public var defaultTemplateID = "builtin.general"
    public var engine = EngineChoice.claudeCLI
    public var model = EngineChoice.claudeCLI.defaultModel
    public var claudePath = ""
    public var geminiPath = ""
    public var codexPath = ""
    public var pauseMusic = false
    public var syncMute = true
    public var arrangeWindows = false
    public var captureMeetingWindow = false
    public var consentReminder = true
    public var consentMessage = tr(AppSettings.consentEnglish, AppSettings.consentHebrew)
    public var markdownFolder: String?
    public var dictationHotKey = HotKey(keyCode: 49, modifiers: 0x0A00, display: tr("⌥⇧ Space", "⌥⇧ רווח"))
    public var recordHotKey = HotKey(keyCode: 15, modifiers: 0x0A00, display: "⌥⇧ R")
    public var dictationWakeWord = "Meetsmith"
    public var dictationStyles: [String: DictationStyle] = [:]
    public var automaticBriefs = true
    /// Mails the user wrote, shown to the model so that drafts sound like them.
    public var writingSamples: [String] = []
    /// The skill that guides the printed meeting document: a name in ~/.claude/skills or a path. The default's rules are built in.
    public var documentSkill = DocumentSkill.builtIn

    public static let consentEnglish = "Hi, I'm recording this meeting for myself with Meetsmith so I can summarize it. If anyone prefers I don't, I'll stop right away."
    public static let consentHebrew = "היי, אני מתעד לעצמי את הפגישה באפליקציית Meetsmith ומסכם אותה. אם מישהו מעדיף שלא, אעצור מיד."

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<AppSettings, T>) {
            if let value = try? box.decodeIfPresent(T.self, forKey: key) { self[keyPath: path] = value }
        }
        read(.didOnboard, \.didOnboard); read(.language, \.language); read(.profile, \.profile); read(.appearance, \.appearance)
        read(.excludedCalendarIDs, \.excludedCalendarIDs); read(.showInMenuBar, \.showInMenuBar); read(.showEventsWithoutGuests, \.showEventsWithoutGuests)
        read(.calendarPrompts, \.calendarPrompts); read(.micPrompts, \.micPrompts); read(.mutedBundleIDs, \.mutedBundleIDs)
        read(.cameraPrompts, \.cameraPrompts); read(.notifyMinutesBefore, \.notifyMinutesBefore); read(.googleCalendarViaClaude, \.googleCalendarViaClaude)
        read(.verifyWithAccessibility, \.verifyWithAccessibility); read(.autoStart, \.autoStart); read(.autoStop, \.autoStop); read(.switchMeetings, \.switchMeetings)
        read(.transcriptLocale, \.transcriptLocale); if let stored = try? box.decodeIfPresent(String.self, forKey: .summaryLanguage) { summaryLanguage = SummaryLanguage.reading(stored) }; read(.echoCancellation, \.echoCancellation)
        read(.retention, \.retention); read(.launchAtLogin, \.launchAtLogin)
        retentionActivatedAt = try? box.decodeIfPresent(Date.self, forKey: .retentionActivatedAt)
        read(.defaultTemplateID, \.defaultTemplateID); read(.engine, \.engine); read(.model, \.model); read(.claudePath, \.claudePath); read(.geminiPath, \.geminiPath); read(.codexPath, \.codexPath)
        read(.pauseMusic, \.pauseMusic); read(.syncMute, \.syncMute); read(.arrangeWindows, \.arrangeWindows); read(.captureMeetingWindow, \.captureMeetingWindow)
        read(.consentReminder, \.consentReminder); read(.consentMessage, \.consentMessage)
        markdownFolder = try? box.decodeIfPresent(String.self, forKey: .markdownFolder)
        read(.dictationHotKey, \.dictationHotKey); read(.recordHotKey, \.recordHotKey); read(.dictationWakeWord, \.dictationWakeWord)
        read(.dictationStyles, \.dictationStyles); read(.automaticBriefs, \.automaticBriefs); read(.writingSamples, \.writingSamples)
        read(.documentSkill, \.documentSkill)
    }

    /// The path the user gave for the chosen tool, if any.
    public var commandPath: String {
        switch engine { case .geminiCLI: geminiPath; case .codexCLI: codexPath; default: claudePath }
    }

    /// Switches the AI and starts from its default model, since model names differ between providers.
    public mutating func choose(engine choice: EngineChoice) {
        guard choice != engine else { return }
        engine = choice
        model = choice.defaultModel
    }

    /// Moves the defaults that depend on language along with it, but only those the user hasn't changed.
    public mutating func adopt(language new: AppLanguage) {
        let old = language
        guard new != old else { return }
        func value(_ english: String, _ hebrew: String, for language: AppLanguage) -> String { language == .hebrew ? hebrew : english }
        if transcriptLocale == old.speechLocale { transcriptLocale = new.speechLocale }
        if summaryLanguage == (old == .hebrew ? .hebrew : .english) { summaryLanguage = new == .hebrew ? .hebrew : .english }
        let consent = (english: AppSettings.consentEnglish, hebrew: AppSettings.consentHebrew)
        if consentMessage == value(consent.english, consent.hebrew, for: old) { consentMessage = value(consent.english, consent.hebrew, for: new) }
        if dictationHotKey.display == value("⌥⇧ Space", "⌥⇧ רווח", for: old) { dictationHotKey.display = value("⌥⇧ Space", "⌥⇧ רווח", for: new) }
        language = new
    }

    /// Changing the limit restarts the one-week grace period only when moving from "never".
    public mutating func setRetention(_ value: Retention, now: Date) {
        if retention == .off || retentionActivatedAt == nil { retentionActivatedAt = now }
        retention = value
    }
}
