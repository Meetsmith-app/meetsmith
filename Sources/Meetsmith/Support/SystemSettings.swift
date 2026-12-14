import AppKit
import AVFoundation
import MeetsmithCore
import ServiceManagement

enum SystemSettings {
    enum Pane: String { case microphone = "Privacy_Microphone", systemAudio = "Privacy_AudioCapture", calendar = "Privacy_Calendars", accessibility = "Privacy_Accessibility", screen = "Privacy_ScreenCapture" }
    @MainActor static func open(_ pane: Pane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") { NSWorkspace.shared.open(url) }
    }
    /// Where a Google or Exchange account is added so the Calendar app, and so Meetsmith, sees its events.
    @MainActor static func openInternetAccounts() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension") { NSWorkspace.shared.open(url) }
    }
}

enum LoginItem {
    /// Runs only from the switch in Settings.
    static func set(_ on: Bool) throws { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
}

extension AppModel {
    func installSpeech() {
        notice = Notice(text: tr("Downloading the transcription model", "מוריד את מודל התמלול"))
        Task {
            do { try await AppleSpeechEngine.install(locale: settings.transcriptLocale); speechInstalled = true; notice = Notice(text: tr("Transcription model installed", "מודל התמלול מותקן")) } catch { notice = Notice(text: tr("Install failed: \(error.localizedDescription)", "ההתקנה נכשלה: \(error.localizedDescription)"), isError: true) }
        }
    }
    func setLaunchAtLogin(_ on: Bool) { if attempt({ try LoginItem.set(on) }) != nil { settings.launchAtLogin = on } }

    /// Ratings stay on this Mac, next to the brief.
    func rateBrief(_ eventID: String, good: Bool) {
        attempt { try store.setSetting("brief-rating-\(eventID)", good ? "good" : "bad") }
        notice = Notice(text: tr("Thanks. The rating is saved on your Mac.", "תודה. הדירוג נשמר במחשב שלך."))
    }
    func pickFolder() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
