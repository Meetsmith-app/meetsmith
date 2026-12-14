import Carbon.HIToolbox
import MeetsmithCore
import SwiftUI

struct SettingsView: View {
    enum Tab: String, CaseIterable {
        case general, meetings, speech, writing, dictation, data
        var label: String { switch self { case .general: tr("General", "כללי"); case .meetings: tr("Meetings", "פגישות"); case .speech: tr("Transcript", "תמלול"); case .writing: tr("Summaries", "סיכומים"); case .dictation: tr("Dictation", "הכתבה"); case .data: tr("Data", "נתונים") } }
    }
    @State var tab = Tab.general
    var body: some View {
        Page(title: tr("Settings", "הגדרות"), width: 720) { EmptyView() } content: {
            Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            switch tab {
            case .general: GeneralSettings()
            case .meetings: MeetingSettings()
            case .speech: SpeechSettings()
            case .writing: WritingSettings()
            case .dictation: DictationSettings()
            case .data: DataSettings()
            }
        }
    }
}

struct Group2<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View { VStack(alignment: .leading, spacing: 8) { Text(title).font(Theme.heading).foregroundStyle(Theme.ink); Card { VStack(alignment: .leading, spacing: 12) { content } } } }
}

struct Choice: View {
    let title: String
    var text = ""
    @Binding var isOn: Bool
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) { Text(title).font(Theme.body).foregroundStyle(Theme.ink); if !text.isEmpty { Text(text.rtl).font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) } }.frame(maxWidth: .infinity, alignment: .leading)
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.frame(minHeight: 28)
    }
}

struct Labeled<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View { HStack { Text(title).font(Theme.body).foregroundStyle(Theme.ink); Spacer(); content }.frame(minHeight: 28) }
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Group2(title: tr("About me", "עליי")) {
            HStack { TextField(tr("Name", "שם"), text: $model.settings.profile.name).field(); TextField(tr("Role", "תפקיד"), text: $model.settings.profile.role).field() }
            TextField(tr("Company", "חברה"), text: $model.settings.profile.company).field()
            TextField(tr("What the company does, in one sentence", "מה החברה עושה, במשפט אחד"), text: $model.settings.profile.companyDescription, axis: .vertical).lineLimit(1...3).field()
        }
        Group2(title: tr("App", "האפליקציה")) {
            Labeled(title: tr("Language", "שפה")) {
                Picker(tr("Language", "שפה"), selection: Binding(get: { model.settings.language }, set: { model.settings.adopt(language: $0) })) {
                    ForEach(AppLanguage.allCases, id: \.self) { Text($0.label).tag($0) }
                }.labelsHidden().fixedSize()
            }
            Labeled(title: tr("Appearance", "מראה")) { Picker(tr("Appearance", "מראה"), selection: $model.settings.appearance) { ForEach(AppearanceChoice.allCases, id: \.self) { Text($0.label).tag($0) } }.labelsHidden().fixedSize() }
            Choice(title: tr("Open at login", "פתיחה עם הפעלת המחשב"), isOn: Binding(get: { model.settings.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            Choice(title: tr("Next meeting in the menu bar", "הפגישה הבאה בשורת התפריטים"), isOn: $model.settings.showInMenuBar)
            HotKeyRow(title: tr("Shortcut to start and stop recording", "קיצור לתחילת תיעוד ולעצירה"), key: $model.settings.recordHotKey)
        }
        Group2(title: tr("Permissions", "הרשאות")) { PermissionList() }
    }
}

struct MeetingSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Group2(title: tr("Recording suggestions", "הצעות לתעד")) {
            Choice(title: tr("Before a calendar meeting", "לפני פגישה מהיומן"), text: tr("About a minute before it starts, in the top corner of the screen.", "כדקה לפני ההתחלה, בפינה הימנית העליונה."), isOn: $model.settings.calendarPrompts)
            Choice(title: tr("When a meeting app turns on the microphone", "כשנפתח מיקרופון באפליקציית פגישות"), text: tr("Zoom, Teams, Google Meet in the browser and more. Works without a calendar too. The suggestion disappears after 20 seconds.", "Zoom, Teams, Google Meet בדפדפן ועוד. עובד גם בלי יומן. ההצעה נעלמת אחרי 20 שניות."), isOn: $model.settings.micPrompts)
            Choice(title: tr("When a camera turns on", "כשהמצלמה נפתחת"), text: tr("In any app. Meetsmith only checks whether a camera is on, without seeing the picture.", "בכל אפליקציה. Meetsmith רק בודק אם המצלמה פועלת, בלי לראות את התמונה."), isOn: $model.settings.cameraPrompts)
            Labeled(title: tr("Notify before a meeting", "התראה לפני פגישה")) { Picker(tr("Notify before a meeting", "התראה לפני פגישה"), selection: $model.settings.notifyMinutesBefore) { ForEach([0, 1, 2, 5, 10], id: \.self) { Text($0 == 0 ? tr("Never", "בלי") : tr("\($0) min before", "\($0) דק׳ לפני")).tag($0) } }.labelsHidden().fixedSize() }
            if !model.settings.mutedBundleIDs.isEmpty {
                Text(tr("Don't suggest for", "לא להציע עבור")).font(Theme.small).foregroundStyle(Theme.muted)
                ForEach(model.settings.mutedBundleIDs.sorted(), id: \.self) { id in HStack { Text(MeetingApps.known.first { $0.bundleID == id }?.name ?? id).font(Theme.body); Spacer(); Button(tr("Suggest again", "להציע שוב")) { model.settings.mutedBundleIDs.remove(id) }.buttonStyle(QuietButton()) } }
            }
        }
        Group2(title: tr("Start and stop", "התחלה ועצירה")) {
            Choice(title: tr("Verify with the meeting window", "אימות לפי חלון הפגישה"), text: tr("Needs Accessibility permission. Meetsmith reads only the button names in the meeting window.", "דורש הרשאת נגישות. Meetsmith קורא רק את שמות הכפתורים בחלון הפגישה."), isOn: Binding(get: { model.settings.verifyWithAccessibility }, set: { on in model.settings.verifyWithAccessibility = on; if !on { model.settings.autoStart = false }; if on, !AXWindowReader().isTrusted { AXWindowReader.askForPermission() } }))
            Choice(title: tr("Start recording on its own", "להתחיל לתעד לבד"), text: tr("Only after it sees you joined a meeting, with a countdown you can cancel.", "רק אחרי שרואים שנכנסת לפגישה, ועם ספירה לאחור שאפשר לבטל."), isOn: $model.settings.autoStart).disabled(!model.settings.verifyWithAccessibility)
            Choice(title: tr("Stop on its own when the call ends", "לעצור לבד כשהשיחה נגמרת"), isOn: $model.settings.autoStop)
            Choice(title: tr("Switch to a new note when you change meetings", "לעבור לפתק חדש כשעוברים פגישה"), isOn: $model.settings.switchMeetings)
        }
        Group2(title: tr("During a meeting", "בזמן פגישה")) {
            Choice(title: tr("Remind me to tell the attendees", "להזכיר לי לעדכן את המשתתפים"), isOn: $model.settings.consentReminder)
            TextField(tr("Message to copy", "ההודעה להעתקה"), text: $model.settings.consentMessage, axis: .vertical).lineLimit(2...4).field()
            Choice(title: tr("Don't transcribe me while I'm muted", "לא לתמלל אותי כשאני מושתק בשיחה"), text: tr("Needs verification with the meeting window.", "דורש אימות לפי חלון הפגישה."), isOn: $model.settings.syncMute)
            Choice(title: tr("Pause music", "להשהות מוזיקה"), text: tr("Music and Spotify, if they're playing when recording starts.", "Music ו-Spotify, אם הן מנגנות כשהתיעוד מתחיל."), isOn: $model.settings.pauseMusic)
            Choice(title: tr("Place the meeting window next to the note", "לסדר את חלון הפגישה ליד הפתק"), text: tr("Needs Accessibility permission.", "דורש הרשאת נגישות."), isOn: $model.settings.arrangeWindows)
            Choice(title: tr("Save pictures of slides", "לשמור תמונות של שקפים"), text: tr("Only from the meeting window, and only after verification. Needs Screen Recording permission.", "רק מחלון הפגישה, ורק אחרי אימות. דורש הרשאת צילום מסך."), isOn: Binding(get: { model.settings.captureMeetingWindow }, set: { on in model.settings.captureMeetingWindow = on; if on, !MeetingWindowCamera.hasPermission { MeetingWindowCamera.askForPermission() } }))
            Choice(title: tr("Prepare a brief before meetings", "להכין תדריך לפני פגישה"), isOn: $model.settings.automaticBriefs)
        }
        Group2(title: tr("Calendars", "יומנים")) {
            if model.calendars.isEmpty { Text(model.calendarAccess == .granted ? tr("No calendars found", "לא נמצאו יומנים") : tr("Calendar isn't connected", "היומן לא מחובר")).font(Theme.body).foregroundStyle(Theme.muted) }
            ForEach(model.calendars) { item in Choice(title: item.name, text: item.account, isOn: Binding(get: { !model.settings.excludedCalendarIDs.contains(item.id) }, set: { if $0 { model.settings.excludedCalendarIDs.remove(item.id) } else { model.settings.excludedCalendarIDs.insert(item.id) } })) }
            Choice(title: tr("Also show events without attendees", "להציג גם אירועים בלי משתתפים"), isOn: $model.settings.showEventsWithoutGuests)
            HStack { Text(tr("Google Calendar works best through macOS Internet Accounts.", "יומן Google נכנס הכי טוב דרך חשבונות האינטרנט של macOS.")).font(Theme.small).foregroundStyle(Theme.muted); Spacer(); Button(tr("Internet Accounts", "חשבונות אינטרנט")) { SystemSettings.openInternetAccounts() }.buttonStyle(QuietButton()) }
            Choice(title: tr("Google Calendar through Claude too", "יומן Google גם דרך Claude"), text: model.googleProblem ?? tr("Reads the main calendar in your Claude account every 15 minutes. A meeting already in your Mac's calendar won't show up twice.", "קורא את היומן הראשי בחשבון Claude שלך, כל 15 דקות. פגישה שכבר מופיעה ביומן של המחשב לא תופיע פעמיים."), isOn: $model.settings.googleCalendarViaClaude)
            HStack { Button(tr("Sync now", "סנכרון עכשיו")) { Task { await model.syncCalendar(force: true) } }.buttonStyle(QuietButton()); if case .upToDate(let date) = model.calendarState { Text(tr("Updated at \(Clock.time(date))", "עודכן ב-\(Clock.time(date))")).font(Theme.small).foregroundStyle(Theme.muted) } }
        }
    }
}

struct SpeechSettings: View {
    @Environment(AppModel.self) private var model
    @State private var term = ""
    @State private var phrase = ""
    @State private var replacement = ""
    private let locales = [("en_US", tr("English (US)", "אנגלית, ארה״ב")), ("he_IL", tr("Hebrew", "עברית")), ("en_GB", tr("English (UK)", "אנגלית, בריטניה")), ("fr_FR", tr("French", "צרפתית")), ("es_ES", tr("Spanish", "ספרדית")), ("de_DE", tr("German", "גרמנית")), ("ar_SA", tr("Arabic", "ערבית")), ("ru_RU", tr("Russian", "רוסית"))]
    var body: some View {
        @Bindable var model = model
        let _ = model.revision
        let entries = (try? model.store.vocabulary()) ?? []
        Group2(title: tr("Language and audio", "שפה וקול")) {
            Labeled(title: tr("Spoken language", "שפת הדיבור")) { Picker(tr("Spoken language", "שפת הדיבור"), selection: $model.settings.transcriptLocale) { ForEach(locales, id: \.0) { Text($0.1).tag($0.0) } }.labelsHidden().fixedSize() }
                .onChange(of: model.settings.transcriptLocale) { _, locale in Task { model.speechInstalled = await AppleSpeechEngine.isInstalled(locale: locale) } }
            if !model.speechInstalled { Strip(symbol: "arrow.down.circle", text: tr("The transcription model for this language isn't installed.", "מודל התמלול לשפה הזו לא מותקן."), tint: Theme.mine, button: tr("Install", "התקנה")) { model.installSpeech() } }
            Choice(title: tr("Echo cancellation", "ביטול הד"), text: tr("Without headphones, it keeps other people's voices from being recorded as yours.", "כשאין אוזניות, מונע מהקול של האחרים להירשם כשלך."), isOn: $model.settings.echoCancellation)
        }
        Group2(title: tr("My words", "מילים שלי")) {
            Text(tr("Names and terms the transcription should know.", "שמות ומונחים שהתמלול צריך להכיר.")).font(Theme.small).foregroundStyle(Theme.muted)
            FlowLayout { ForEach(entries.filter { $0.replacement == nil }) { entry in Button { model.change { try model.store.deleteVocabulary(entry.id) } } label: { HStack(spacing: 5) { Text(entry.term); Image(systemName: "xmark").font(.system(size: 9)) }.font(.system(size: 13)).foregroundStyle(Theme.ink).padding(.horizontal, 10).frame(height: 26).background(Theme.raised, in: .capsule) }.buttonStyle(.plain).accessibilityLabel(tr("Delete \(entry.term)", "מחיקת \(entry.term)")) } }
            HStack { TextField(tr("Term", "מונח"), text: $term).field().onSubmit(addTerm); Button(tr("Add", "הוספה"), action: addTerm).buttonStyle(QuietButton()).disabled(term.isEmpty) }
        }
        Group2(title: tr("Dictation shortcuts", "קיצורים להכתבה")) {
            Text(tr("When you say the phrase while dictating, the full text is written instead.", "כשאומרים את הביטוי בהכתבה, נכתב במקומו הטקסט המלא.")).font(Theme.small).foregroundStyle(Theme.muted)
            ForEach(entries.filter { $0.replacement != nil }) { entry in HStack { VStack(alignment: .leading) { Text(entry.term).font(.system(size: 14, weight: .medium)); Text(entry.replacement ?? "").font(Theme.small).foregroundStyle(Theme.muted).lineLimit(2) }; Spacer(); IconButton(symbol: "trash", label: tr("Delete \(entry.term)", "מחיקת \(entry.term)")) { model.change { try model.store.deleteVocabulary(entry.id) } } } }
            TextField(tr("What you say", "מה אומרים"), text: $phrase).field()
            TextField(tr("What gets written", "מה נכתב"), text: $replacement, axis: .vertical).lineLimit(1...4).field()
            Button(tr("Add shortcut", "הוספת קיצור")) { model.change { try model.store.save(Store.VocabularyEntry(term: phrase, replacement: replacement)) }; phrase = ""; replacement = "" }.buttonStyle(QuietButton()).disabled(phrase.isEmpty || replacement.isEmpty)
        }
    }
    private func addTerm() { guard !term.isEmpty else { return }; model.change { try model.store.save(Store.VocabularyEntry(term: term)) }; term = "" }
}

struct WritingSettings: View {
    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var hasKey = false
    @State private var sample = ""
    @State private var checking = false
    var body: some View {
        @Bindable var model = model
        Group2(title: tr("Who writes", "מי כותב")) {
            Picker(tr("Who writes", "מי כותב"), selection: Binding(get: { model.settings.engine }, set: { model.settings.choose(engine: $0); readKey() })) {
                ForEach(EngineChoice.allCases, id: \.self) { Text($0.label).tag($0) }
            }.pickerStyle(.radioGroup).labelsHidden()
            Text(tr("Only the meeting text goes to the AI you choose here. Audio never leaves your Mac.", "רק הטקסט של הפגישה נשלח ל-AI שבחרת כאן. הקול לא יוצא מהמק.")).font(Theme.small).foregroundStyle(Theme.muted)
            if let command = model.settings.engine.command {
                Text(tr("Uses the \(command) command you're already signed in to. To install it:", "משתמש בפקודה \(command) שכבר מחוברת אצלך. להתקנה:")).font(Theme.small).foregroundStyle(Theme.muted)
                Text(model.settings.engine.installHint ?? "").font(.system(.caption, design: .monospaced)).textSelection(.enabled).environment(\.layoutDirection, .leftToRight)
                TextField(tr("Path to \(command), only if it isn't found on its own", "מיקום \(command), רק אם לא נמצא לבד"), text: pathBinding).field().environment(\.layoutDirection, .leftToRight)
            } else if let name = model.settings.engine.keyName {
                Text(hasKey ? tr("The key is stored in your Mac's Keychain.", "המפתח שמור ב-Keychain של המק.") : tr("The key will be stored in your Mac's Keychain, not in a file.", "המפתח יישמר ב-Keychain של המק ולא בקובץ.")).font(Theme.small).foregroundStyle(Theme.muted)
                HStack {
                    SecureField(tr("API key", "מפתח API"), text: $key).field()
                    Button(tr("Save", "שמירה")) { model.attempt { try model.services.secrets.write(name, key) }; key = ""; readKey() }.buttonStyle(QuietButton()).disabled(key.isEmpty)
                    if hasKey { Button(tr("Delete", "מחיקה")) { model.attempt { try model.services.secrets.write(name, nil) }; readKey() }.buttonStyle(QuietButton()) }
                }
            }
            Labeled(title: tr("Model", "מודל")) {
                TextField(model.settings.engine.defaultModel.isEmpty ? tr("The tool's default", "ברירת המחדל של הכלי") : tr("Model", "מודל"), text: $model.settings.model).field().frame(width: 220).environment(\.layoutDirection, .leftToRight)
            }
            Button(checking ? tr("Checking", "בודק") : tr("Test connection", "בדיקת החיבור")) { checking = true; Task { await model.checkEngine(); checking = false } }.buttonStyle(QuietButton()).disabled(checking)
        }.onAppear(perform: readKey)
        Group2(title: tr("Summary", "סיכום")) {
            Labeled(title: tr("Summary language", "שפת הסיכום")) { Picker(tr("Summary language", "שפת הסיכום"), selection: $model.settings.summaryLanguage) { ForEach(SummaryLanguage.allCases, id: \.self) { Text($0.label).tag($0) } }.labelsHidden().fixedSize() }
            Labeled(title: tr("Default template", "תבנית ברירת המחדל")) { Picker(tr("Template", "תבנית"), selection: $model.settings.defaultTemplateID) { ForEach(model.templates) { Text($0.name).tag($0.id) } }.labelsHidden().fixedSize() }
            Labeled(title: tr("Skill for the PDF document", "סקיל למסמך PDF")) { TextField(tr("Skill name or path", "שם סקיל או נתיב"), text: $model.settings.documentSkill).field().frame(width: 240).environment(\.layoutDirection, .leftToRight) }
            Text(documentSkillNote).font(Theme.small).foregroundStyle(Theme.muted)
        }
        Group2(title: tr("My email style", "סגנון המיילים שלי")) {
            Text(tr("Paste up to five emails you wrote, and drafts will be written in their style.", "הדבק עד חמישה מיילים שכתבת, והטיוטות ייכתבו בסגנון שלהם.")).font(Theme.small).foregroundStyle(Theme.muted)
            ForEach(Array(model.settings.writingSamples.enumerated()), id: \.offset) { index, text in HStack { Text(text).font(.system(size: 13)).lineLimit(1); Spacer(); IconButton(symbol: "trash", label: tr("Delete sample", "מחיקת הדוגמה")) { model.settings.writingSamples.remove(at: index) } } }
            if model.settings.writingSamples.count < 5 { TextField(tr("Sample", "דוגמה"), text: $sample, axis: .vertical).lineLimit(2...5).field(); Button(tr("Add sample", "הוספת דוגמה")) { model.settings.writingSamples.append(String(sample.prefix(4000))); sample = "" }.buttonStyle(QuietButton()).disabled(sample.isEmpty) }
        }
    }
    private var documentSkillNote: String {
        let name = model.settings.documentSkill.trimmingCharacters(in: .whitespaces)
        if name.isEmpty || name == DocumentSkill.builtIn { return tr("The rules of \(DocumentSkill.builtIn) for right-to-left Hebrew are built into Meetsmith. Nothing to install.", "הכללים של \(DocumentSkill.builtIn) לעברית מימין לשמאל כבר בנויים ב-Meetsmith. לא צריך להתקין כלום.") }
        return DocumentSkill.file(named: name) == nil ? tr("No SKILL.md with this name was found in ~/.claude/skills. The document will follow the built-in rules.", "לא נמצא SKILL.md בשם הזה בתיקייה ‎~/.claude/skills. המסמך ייכתב לפי הכללים המובנים.") : tr("The instructions in this skill will guide how the document is written.", "ההנחיות מהסקיל הזה ינחו את ניסוח המסמך.")
    }
    private func readKey() { hasKey = model.settings.engine.keyName.flatMap { model.services.secrets.read($0) }?.isEmpty == false }
    private var pathBinding: Binding<String> {
        Binding(get: { model.settings.commandPath }, set: { value in
            switch model.settings.engine { case .geminiCLI: model.settings.geminiPath = value; case .codexCLI: model.settings.codexPath = value; default: model.settings.claudePath = value }
        })
    }
}

struct DictationSettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        Group2(title: tr("Dictation in any app", "הכתבה לכל אפליקציה")) {
            Text(tr("Press the shortcut to start listening. Press it again to type what you said where the cursor is. Dictation isn't saved.", "לחיצה על הקיצור מתחילה להקשיב. לחיצה נוספת כותבת את מה שאמרת במקום שבו עומד הסמן. ההכתבה לא נשמרת.")).font(Theme.body).foregroundStyle(Theme.muted)
            HotKeyRow(title: tr("Shortcut", "קיצור"), key: $model.settings.dictationHotKey)
            Labeled(title: tr("Wake word", "מילת פנייה")) { TextField(tr("Wake word", "מילת פנייה"), text: $model.settings.dictationWakeWord).field().frame(width: 160) }
            Text(tr("When a sentence starts with this word, for example \u{201C}\(model.settings.dictationWakeWord), draft a short reply\u{201D}, the AI writes the text.", "כשהמשפט מתחיל במילה הזו, למשל \u{201D}\(model.settings.dictationWakeWord), נסח תשובה קצרה\u{201D}, Claude כותב את הטקסט.")).font(Theme.small).foregroundStyle(Theme.muted)
            if !AXWindowReader().isTrusted { Strip(symbol: "macwindow", text: tr("Without Accessibility permission the text is copied, and you paste it yourself.", "בלי הרשאת נגישות הטקסט מועתק, וצריך להדביק אותו."), tint: Theme.mine, button: tr("Permission", "הרשאה")) { AXWindowReader.askForPermission() } }
        }
        Group2(title: tr("Punctuation per app", "פיסוק לפי אפליקציה")) {
            ForEach(model.settings.dictationStyles.keys.sorted(), id: \.self) { id in
                HStack { Text(name(id)).font(Theme.body); Spacer(); Picker(name(id), selection: Binding(get: { model.settings.dictationStyles[id] ?? .asSpoken }, set: { model.settings.dictationStyles[id] = $0 })) { ForEach(DictationStyle.allCases, id: \.self) { Text($0.label).tag($0) } }.labelsHidden().fixedSize(); IconButton(symbol: "trash", label: tr("Remove \(name(id))", "הסרת \(name(id))")) { model.settings.dictationStyles[id] = nil } }
            }
            Menu(tr("Add app", "הוספת אפליקציה")) { ForEach(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }, id: \.processIdentifier) { app in if let id = app.bundleIdentifier { Button(app.localizedName ?? id) { model.settings.dictationStyles[id] = .noFinalPeriod } } } }.fixedSize()
        }
    }
    private func name(_ id: String) -> String { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id }
}

struct DataSettings: View {
    @Environment(AppModel.self) private var model
    @State private var erasing = false
    var body: some View {
        @Bindable var model = model
        Group2(title: tr("Delete transcripts", "מחיקת תמלולים")) {
            Labeled(title: tr("Delete transcripts", "למחוק תמלולים")) { Picker(tr("Delete transcripts", "למחוק תמלולים"), selection: Binding(get: { model.settings.retention }, set: { model.settings.setRetention($0, now: Date()) })) { ForEach(Retention.allCases, id: \.self) { Text($0.label).tag($0) } }.labelsHidden().fixedSize() }
            Text(tr("Summaries and notes stay. A transcript you marked to keep forever isn't deleted. The first deletion happens no sooner than a week after you change this setting.", "הסיכומים והפתקים נשארים. תמלול שסימנת לשמירה לתמיד לא נמחק. המחיקה הראשונה קורית לכל המוקדם שבוע אחרי שינוי ההגדרה.")).font(Theme.small).foregroundStyle(Theme.muted)
        }
        Group2(title: tr("Export", "ייצוא")) {
            Text(tr("One sheet with all notes, summaries, tasks and transcripts.", "גיליון אחד עם כל הפתקים, הסיכומים, המשימות והתמלולים.")).font(Theme.small).foregroundStyle(Theme.muted)
            Button(tr("Export everything", "ייצוא הכול")) { if let data = model.attempt({ try Exporter.csv(store: model.store) }) { model.save(data, name: tr("Meetsmith \(Exporter.fileDate(Date())).csv", "Meetsmith \(Exporter.fileDate(Date())).csv")) } }.buttonStyle(QuietButton())
        }
        Group2(title: tr("Location and size", "מיקום ונפח")) {
            Text(model.store.home.path).font(Theme.small).foregroundStyle(Theme.muted).textSelection(.enabled).environment(\.layoutDirection, .leftToRight)
            Text(ByteCountFormatter.string(fromByteCount: Int64(model.store.databaseBytes()), countStyle: .file)).font(Theme.body)
            Button(tr("Show in Finder", "הצגה ב-Finder")) { NSWorkspace.shared.activateFileViewerSelecting([model.store.home]) }.buttonStyle(QuietButton())
        }
        Group2(title: tr("Delete everything", "מחיקת הכול")) {
            Text(tr("Deletes all of Meetsmith's notes, transcripts, settings and keys, and quits the app.", "מוחק את כל הפתקים, התמלולים, ההגדרות והמפתחות של Meetsmith וסוגר את האפליקציה.")).font(Theme.small).foregroundStyle(Theme.muted)
            Button(tr("Delete all data", "מחיקת כל הנתונים")) { erasing = true }.buttonStyle(FilledButton(tint: Theme.record, text: Theme.onRecord))
        }.confirmationDialog(tr("Delete all of Meetsmith's data?", "למחוק את כל הנתונים של Meetsmith?"), isPresented: $erasing) { Button(tr("Delete everything", "מחיקת הכול"), role: .destructive) { model.eraseAllData() } } message: { Text(tr("This can't be undone. Export first if you want a copy.", "אי אפשר לבטל את זה. כדאי לייצא קודם.")) }
    }
}
