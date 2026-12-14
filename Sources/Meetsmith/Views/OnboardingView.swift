import AVFoundation
import MeetsmithCore
import SwiftUI

struct PermissionList: View {
    @Environment(AppModel.self) private var model
    @State private var microphone = MicCapture.permission
    @State private var computerSound = SystemTapCapture.permission
    @State private var accessibility = AXWindowReader().isTrusted
    @State private var screen = MeetingWindowCamera.hasPermission
    var showsOptional = true
    var body: some View {
        VStack(spacing: 0) {
            row("mic", tr("Microphone", "מיקרופון"), tr("To transcribe what you say.", "כדי לתמלל את מה שאתה אומר."), microphone) { Task { _ = await AVCaptureDevice.requestAccess(for: .audio); microphone = MicCapture.permission } } settings: { SystemSettings.open(.microphone) }
            row("speaker.wave.2", tr("Computer audio", "קול המחשב"), tr("To transcribe the other attendees.", "כדי לתמלל את שאר המשתתפים."), computerSound) { Task { await SystemTapCapture.askForPermission(); computerSound = SystemTapCapture.permission } } settings: { SystemSettings.open(.systemAudio) }
            row("calendar", tr("Calendar", "יומן"), tr("To suggest recording before a meeting and match attendees.", "כדי להציע תיעוד לפני פגישה ולשייך משתתפים."), model.calendarAccess) { Task { await model.connectCalendar() } } settings: { SystemSettings.open(.calendar) }
            if showsOptional {
                row("macwindow", tr("Accessibility, optional", "נגישות, לא חובה"), tr("To tell when you've joined a meeting, who's speaking and when you're muted.", "כדי לזהות שנכנסת לפגישה, מי מדבר ומתי השתקת."), accessibility ? .granted : .notAsked) { AXWindowReader.askForPermission() } settings: { SystemSettings.open(.accessibility) }
                row("camera.viewfinder", tr("Screen recording, optional", "צילום מסך, לא חובה"), tr("To save pictures of slides from the meeting window only.", "כדי לשמור תמונות של שקפים מחלון הפגישה בלבד."), screen ? .granted : .notAsked) { MeetingWindowCamera.askForPermission() } settings: { SystemSettings.open(.screen) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in microphone = MicCapture.permission; computerSound = SystemTapCapture.permission; accessibility = AXWindowReader().isTrusted; screen = MeetingWindowCamera.hasPermission; Task { await model.syncCalendar() } }
    }
    private func row(_ symbol: String, _ title: String, _ text: String, _ state: CalendarAccess?, ask: @escaping () -> Void, settings: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(Theme.accent).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink); Text(text).font(.system(size: 13)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }.frame(maxWidth: .infinity, alignment: .leading)
            switch state {
            case .granted: Label(tr("Allowed", "יש הרשאה"), systemImage: "checkmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.good)
            case .denied, nil: Button(tr("Open Settings", "להגדרות")) { settings() }.buttonStyle(QuietButton())
            case .notAsked: Button(tr("OK", "אישור")) { ask() }.buttonStyle(QuietButton())
            }
        }.frame(minHeight: 58)
    }
}

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 12) {
                    Mark(size: 44, tile: true)
                    Spacer()
                    Picker(tr("Language", "שפה"), selection: Binding(get: { model.settings.language }, set: { model.settings.adopt(language: $0) })) {
                        ForEach(AppLanguage.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("Meetsmith remembers the meeting, so you can be in it", "Meetsmith זוכר את הפגישה, כדי שתוכל להיות בה")).font(.system(size: 28, weight: .bold)).foregroundStyle(Theme.ink)
                    Text(tr("Audio is transcribed on your Mac and deleted right away. The text stays here, and only summaries and answers go through the AI you choose.", "הקול מתומלל במחשב שלך ונמחק מיד. הטקסט נשמר כאן, ורק הסיכומים והתשובות נכתבים דרך חשבון Claude שלך.")).font(.system(size: 15)).foregroundStyle(Theme.muted).lineSpacing(4)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("About you", "מי אתה")).font(Theme.heading)
                    HStack { TextField(tr("Name", "שם"), text: $model.settings.profile.name).field(); TextField(tr("Role", "תפקיד"), text: $model.settings.profile.role).field(); TextField(tr("Company", "חברה"), text: $model.settings.profile.company).field() }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("Your AI", "ה-AI שלך")).font(Theme.heading)
                    Picker(tr("Your AI", "ה-AI שלך"), selection: Binding(get: { model.settings.engine }, set: { model.settings.choose(engine: $0) })) {
                        ForEach(EngineChoice.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.labelsHidden().fixedSize()
                    Text(tr("Use a subscription you already have, or your own API key. You can change this any time in Settings.", "אפשר להשתמש במנוי שכבר יש לך, או במפתח API משלך. אפשר לשנות את זה בכל זמן בהגדרות.")).font(Theme.small).foregroundStyle(Theme.muted)
                }
                VStack(alignment: .leading, spacing: 4) { Text(tr("Permissions", "הרשאות")).font(Theme.heading); PermissionList() }
                Strip(symbol: "hand.raised", text: tr("Before recording, tell the attendees. Meetsmith will remind you and offer a ready message.", "לפני שמתעדים, ספר למשתתפים. Meetsmith יזכיר לך ויציע הודעה מוכנה."))
                Button(tr("Get started", "להתחיל")) { model.settings.didOnboard = true }.buttonStyle(FilledButton()).keyboardShortcut(.defaultAction)
            }.frame(maxWidth: 620, alignment: .leading).padding(36).frame(maxWidth: .infinity)
        }.background(Theme.canvas)
    }
}
