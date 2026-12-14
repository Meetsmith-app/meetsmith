import AppKit
import MeetsmithCore
import SwiftUI

/// Draws every screen from invented data into PNG files. The windows are never put on screen.
@MainActor enum Snapshots {
    static func run(folder: URL) async throws -> Bool {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let home = Demo.temporaryHome(), store = try Store(home: home), emptyHome = Demo.temporaryHome(), emptyStore = try Store(home: emptyHome)
        defer { try? FileManager.default.removeItem(at: home); try? FileManager.default.removeItem(at: emptyHome) }
        try Demo.seed(store)
        var count = 0
        func full(_ name: String, _ store: Store, access: CalendarAccess = .granted, width: CGFloat = 1080, height: CGFloat = 740, dark: Bool = false, _ change: @MainActor (AppModel) -> Void) async throws {
            let model = AppModel(services: Demo.services(store, access: access))
            if access == .granted { model.calendarAccess = .granted; await model.syncCalendar(force: true) } else { await model.syncCalendar() }
            change(model)
            try await draw(RootView().environment(model), name, width, height, dark, folder); count += 1
        }
        func screen(_ name: String, _ target: Screen, dark: Bool = false, _ change: @escaping @MainActor (AppModel) -> Void = { _ in }) async throws { try await full(name, store, dark: dark) { $0.screen = target; change($0) } }

        try await screen("01-home", .home)
        try await screen("02-home-dark", .home, dark: true)
        try await full("03-home-empty", emptyStore, access: .notAsked) { $0.settings.didOnboard = true }
        try await full("04-home-offline-no-calendar", store, access: .denied) { $0.isOnline = false; $0.speechInstalled = false }
        try await full("05-onboarding", emptyStore, access: .notAsked) { $0.settings.didOnboard = false }
        try await screen("06-note-summary", .note("main"))
        try await screen("07-note-summary-dark", .note("main"), dark: true)
        for (number, tab) in [("08", NoteView.Tab.own), ("09", .transcript), ("10", .ask)] {
            let model = AppModel(services: Demo.services(store)); model.openChat(scope: .note("main"))
            if let note = model.note("main") { try await draw(NoteView(note: note, tab: tab).environment(model).localized(), "\(number)-note-\(tab)", 860, 740, false, folder); count += 1 }
        }
        try await screen("11-summary-writing", .note("main")) { $0.summaryStates["main"] = .writing(["Site launch", "The design is final. Fixes to the checkout screen remain."]) }
        try await screen("12-summary-failed", .note("review")) { $0.summaryStates["review"] = .failed(LLMError.signInRequired.localizedDescription) }
        let gone = AppModel(services: Demo.services(store))
        if let note = gone.note("budget") { try await draw(NoteView(note: note, tab: .transcript).environment(gone).localized(), "13-transcript-deleted", 860, 600, false, folder); count += 1 }
        func recording(_ model: AppModel) {
            model.screen = .note("main")
            model.recording = LiveRecording(noteID: "main", began: Date().addingTimeInterval(-754), state: .recording, partial: [.others: "and then we can go live"], level: [.me: 0.04, .others: 0.12], lastLine: "I'll send over the copy by tomorrow at noon", showConsent: true, heardAnything: true)
        }
        try await full("14-recording-docked", store, width: 500, height: 800) { recording($0) }
        try await full("15-recording-problems", store, width: 500, height: 800) { recording($0); $0.recording?.problem = [.others: CaptureError.permissionDenied(.others).localizedDescription]; $0.recording?.silenceWarning = true; $0.recording?.showConsent = false; $0.recording?.heardAnything = false }
        try await full("16-recording-recovered", store) { model in if var note = model.note("main") { note.recovered = true; model.update(note); model.screen = .note("main") } }
        if var note = try store.note("main") { note.recovered = false; try store.save(note) }
        try await screen("17-search", .home) { $0.isSearching = true }
        try await screen("18-chat-start", .chat)
        try await screen("19-chat-answer", .chat) { model in
            model.messages = [ChatMessage(chatID: "c", role: .user, text: "What did we agree on the budget?", created: Date()), ChatMessage(chatID: "c", role: .assistant, text: "A budget of **$45,000** was approved for the quarter, including maintenance [1].\n- The copy still needs sign-off [2]\n- The launch date is January 12 [2]", sources: [ChatSource(number: 1, noteID: "main", title: "Orchid site launch", segmentID: "s4", excerpt: Demo.lines[4].1), ChatSource(number: 2, noteID: "main", title: "Orchid site launch", segmentID: "s2", excerpt: Demo.lines[2].1)], created: Date())]
        }
        for (name, target) in [("20-folder", Screen.folder("orchid")), ("21-person", .person("dana@orchid.example")), ("22-company", .company("orchid.example")), ("23-people", .people), ("24-companies", .companies), ("25-templates", .templates), ("26-recipes", .recipes), ("27-tasks", .tasks), ("28-connections", .connections), ("29-context", .context), ("30-trash", .trash)] { try await screen(name, target) }
        for (index, tab) in SettingsView.Tab.allCases.enumerated() {
            let model = AppModel(services: Demo.services(store)); await model.syncCalendar(force: true)
            try await draw(SettingsView(tab: tab).environment(model).localized(), "\(31 + index)-settings-\(tab)", 860, 980, false, folder); count += 1
        }
        let model = AppModel(services: Demo.services(store)); await model.syncCalendar(force: true)
        let events = Demo.events(now: Date()), zoom = MeetingApps.known[0]
        if let due = PromptScheduler.plan(events: events, now: events[0].start.addingTimeInterval(-30), enabled: true).first {
            for (name, prompt) in [("40-prompt-calendar", MeetingPrompt.calendar(due)), ("41-prompt-mic", .mic(zoom, nil)), ("42-prompt-countdown", .countdown(zoom, events[0], secondsLeft: 7)), ("42b-prompt-camera", .camera(nil, nil))] { model.prompt = prompt; try await fitted(PromptView().environment(model), name, folder); count += 1 }
        }
        recording(model); try await fitted(PillView().environment(model), "43-pill", folder)
        model.dictation = .listening("Hi Dana, I sent you the build"); try await fitted(DictationView().environment(model), "44-dictation", folder)
        try await fitted(FolderEditor(folder: Folder(name: "Orchid"), isNew: true).environment(model).localized(), "45-folder-editor", folder)
        try await fitted(ImportSheet().environment(model).localized(), "46-import", folder)
        if let note = try store.note("main"), let summary = try store.summaries(noteID: "main").first { try await fitted(FollowUpSheet(draft: FollowUpWriter.basic(note: note, summary: summary, profile: model.settings.profile)).environment(model).localized(), "47-follow-up", folder) }
        try await draw(AutomationEditor(rule: Automation(name: "Send to Slack", filter: .titleContains("status"), action: .webhook("https://example.com/hook"))).environment(model).localized(), "48-automation-editor", 460, 430, false, folder)
        try await draw(SearchOverlay(query: "checkout").environment(model).background(Theme.canvas).localized(), "51-search-results", 860, 560, false, folder)
        try store.removeNote("main", fromFolder: "orchid")
        try await full("52-folder-suggestion", store) { $0.screen = .note("main") }
        try await draw(FolderView(folder: try store.folders().first { $0.id == "orchid" } ?? Folder(name: ""), tab: .files).environment(model).background(Theme.canvas).localized(), "54-folder-files", 760, 560, false, folder)
        try await full("53-settings-dark", store, dark: true) { $0.screen = .settings }
        if let template = model.templates.first { try await fitted(TemplateEditor(template: template).environment(model).localized(), "49-template-editor", folder) }
        try await fitted(BriefCard(event: events[0]).environment({ let m = AppModel(services: Demo.services(store)); m.briefs["now"] = try? store.brief(eventID: "now"); if m.briefs["now"] == nil { var brief = Brief.writing("now", openItems: (try? BriefService(store: store, engine: nil).openItems(for: events[0])) ?? []); brief.state = .ready; brief.text = "Last meeting, the design was signed off and going live was set for January 12."; m.briefs["now"] = brief }; return m }()).padding(20).frame(width: 460).background(Theme.surface).localized(), "50-brief", folder)
        print("\(count + 12) screens in \(folder.path)")
        return true
    }

    private static func fitted<Content: View>(_ view: Content, _ name: String, _ folder: URL) async throws {
        let size = NSHostingView(rootView: view).fittingSize
        try await draw(view, name, max(size.width, 60), max(size.height, 40), false, folder)
    }

    private static func draw<Content: View>(_ view: Content, _ name: String, _ width: CGFloat, _ height: CGFloat, _ dark: Bool, _ folder: URL) async throws {
        let size = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: size, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.backgroundColor = NSColor(Theme.canvas)
        let host = NSHostingView(rootView: view)
        host.frame = size
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: size) else { throw SpeechError.failed("no bitmap") }
        host.cacheDisplay(in: size, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw SpeechError.failed("no png") }
        try png.write(to: folder.appending(path: "\(name).png"))
        window.contentView = nil
    }

    /// The app icon, 1024 pixels, drawn from the same mark as the interface.
    static func icon(to file: URL) throws {
        let side = 1024
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw SpeechError.failed("no canvas") }
        func color(_ hex: Int) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
        // The logo's mark on the macOS icon grid: an 824-point tile inside 1024, drawn from the 128-unit logo.
        let scale = 824.0 / 128.0
        context.translateBy(x: 100, y: 924); context.scaleBy(x: scale, y: -scale)
        context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 128, height: 128), cornerWidth: 26, cornerHeight: 26, transform: nil))
        context.setFillColor(color(0x14171C)); context.fillPath()
        let bubble = CGMutablePath()
        bubble.move(to: CGPoint(x: 26, y: 34)); bubble.addQuadCurve(to: CGPoint(x: 36, y: 24), control: CGPoint(x: 26, y: 24))
        bubble.addLine(to: CGPoint(x: 92, y: 24)); bubble.addQuadCurve(to: CGPoint(x: 102, y: 34), control: CGPoint(x: 102, y: 24))
        bubble.addLine(to: CGPoint(x: 102, y: 76)); bubble.addQuadCurve(to: CGPoint(x: 92, y: 86), control: CGPoint(x: 102, y: 86))
        bubble.addLine(to: CGPoint(x: 52, y: 86)); bubble.addLine(to: CGPoint(x: 36, y: 102)); bubble.addLine(to: CGPoint(x: 38, y: 86)); bubble.addLine(to: CGPoint(x: 36, y: 86))
        bubble.addQuadCurve(to: CGPoint(x: 26, y: 76), control: CGPoint(x: 26, y: 86)); bubble.closeSubpath()
        context.addPath(bubble); context.setFillColor(color(0xE9E4DA)); context.fillPath()
        context.setLineCap(.round); context.setLineWidth(5)
        for (x, top, bottom) in [(44.0, 50.0, 60.0), (52, 42, 68), (60, 35, 75), (68, 45, 65), (76, 39, 71), (84, 49, 61)] {
            context.setStrokeColor(color(x == 60 ? 0xF26A2E : 0x14171C))
            context.move(to: CGPoint(x: x, y: top)); context.addLine(to: CGPoint(x: x, y: bottom)); context.strokePath()
        }
        guard let image = context.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw SpeechError.failed("no image") }
        try png.write(to: file)
    }
}
