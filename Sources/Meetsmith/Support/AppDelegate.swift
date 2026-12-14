import AppKit
import MeetsmithCore
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static let dockedWidth: CGFloat = 500
    let model: AppModel
    private var window: NSWindow?
    private var status: NSStatusItem?
    private var prompt: FloatingPanel?, pill: FloatingPanel?, dictation: FloatingPanel?
    private var shownPrompt: MeetingPrompt?
    private let hotKeys = HotKeys()
    private var notifier: MeetingNotifier?
    private var frameBeforeDocking: NSRect?

    init(model: AppModel) { self.model = model }

    private var menuLanguage = L10n.language

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Menus.main(self)
        model.showWindow = { [weak self] in self?.showWindow() }
        model.dockWindow = { [weak self] in self?.dock($0) }
        model.settingsApplied = { [weak self] in self?.apply($0) }
        let notifier = MeetingNotifier { [weak self] id, action in Task { await self?.model.openNotification(id: id, action: action) } }
        notifier.start()
        self.notifier = notifier
        model.eventsRefreshed = { [weak self] events in guard let self else { return }; self.notifier?.update(events: events, minutesBefore: self.model.settings.notifyMinutesBefore) }
        prompt = FloatingPanel(.topRight, PromptView().environment(model))
        pill = FloatingPanel(.right, PillView().environment(model))
        dictation = FloatingPanel(.bottom, DictationView().environment(model))
        showWindow()
        apply(model.settings)
        model.startLoops()
        watch()
    }

    /// Opens and closes the panels when the model changes.
    private func watch() {
        withObservationTracking {
            let next = model.prompt
            if next == nil { prompt?.hide() } else if next != shownPrompt {
                switch next {
                case .mic(let app, _): if !Self.sameKind(shownPrompt, next) { notifier?.announce(appName: app.name) }
                case .camera(let app, _): if !Self.sameKind(shownPrompt, next) { notifier?.announce(appName: app?.name) }
                default: break
                }
                // SwiftUI draws the new content on its next pass. Measuring before it would size the panel for the old, empty content.
                Task { @MainActor [weak self] in await self?.presentPrompt() }
            }
            shownPrompt = next
            if model.recording == nil { pill?.hide() } else { pill?.show() }
            if model.dictation == .idle { dictation?.hide() } else { dictation?.show() }
            updateStatus()
        } onChange: { Task { @MainActor [weak self] in self?.watch() } }
    }

    /// An offer that only changed its event or seconds is the same offer, and does not bring a second notification.
    private static func sameKind(_ a: MeetingPrompt?, _ b: MeetingPrompt?) -> Bool {
        switch (a, b) {
        case (.mic(let x, _)?, .mic(let y, _)?): x == y
        case (.camera?, .camera?): true
        default: false
        }
    }

    private func presentPrompt() async {
        for _ in 0..<5 {
            try? await Task.sleep(for: .milliseconds(60))
            guard model.prompt != nil, let panel = prompt else { return }
            if panel.isVisible { panel.refit(); return }
            panel.showWhenDrawn()
            if panel.isVisible { DiagnosticLog.shared.write("prompt panel \(AppModel.describe(model.prompt)) shown"); return }
        }
        if model.prompt != nil { prompt?.show() } // as before, rather than nothing at all
        DiagnosticLog.shared.write("prompt panel \(AppModel.describe(model.prompt)) visible=\(prompt?.isVisible ?? false)")
    }

    private func apply(_ settings: AppSettings) {
        if settings.language != menuLanguage { menuLanguage = settings.language; NSApp.mainMenu = Menus.main(self) }
        NSApp.appearance = switch settings.appearance { case .system: nil; case .light: NSAppearance(named: .aqua); case .dark: NSAppearance(named: .darkAqua) }
        let complete = hotKeys.register([(settings.recordHotKey, { [weak self] in Task { await self?.model.toggleRecording() } }), (settings.dictationHotKey, { [weak self] in Task { await self?.model.toggleDictation() } })])
        if !complete { model.notice = Notice(text: tr("One of the shortcuts is taken by another app. You can choose another one in Settings.", "אחד הקיצורים תפוס באפליקציה אחרת. אפשר לבחור אחר בהגדרות."), isError: true) }
        notifier?.update(events: model.events, minutesBefore: settings.notifyMinutesBefore)
        updateStatus()
    }

    // MARK: Window

    func showWindow() {
        if window == nil {
            let made = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 740), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            made.title = "Meetsmith"
            made.minSize = NSSize(width: 460, height: 480)
            made.isReleasedWhenClosed = false
            made.delegate = self
            made.contentView = NSHostingView(rootView: RootView().environment(model))
            if !made.setFrameUsingName("main") { made.center() }
            made.setFrameAutosaveName("main")
            window = made
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Beside the call while recording, back to where it was afterwards.
    private func dock(_ on: Bool) {
        guard let window, let area = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        if on {
            if frameBeforeDocking == nil { frameBeforeDocking = window.frame }
            window.setFrameAutosaveName("")
            window.setFrame(Self.docked(in: area), display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            if model.settings.arrangeWindows, let app = model.recording?.appBundleID, let top = NSScreen.screens.first?.frame.maxY { WindowArranger.place(bundleID: app, in: Self.remaining(in: area), screenHeight: top) }
        } else if let frame = frameBeforeDocking {
            window.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            window.setFrameAutosaveName("main")
            frameBeforeDocking = nil
        }
    }
    static func docked(in area: CGRect) -> CGRect { CGRect(x: area.maxX - dockedWidth, y: area.minY, width: dockedWidth, height: area.height) }
    static func remaining(in area: CGRect) -> CGRect { CGRect(x: area.minX, y: area.minY, width: area.width - dockedWidth, height: area.height) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { showWindow(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.recording != nil else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = tr("A meeting is being recorded", "פגישה מתועדת עכשיו")
        alert.informativeText = tr("Quitting stops the recording. Everything said so far will be saved.", "יציאה תעצור את התיעוד. מה שנאמר עד עכשיו יישמר.")
        alert.addButton(withTitle: tr("Keep recording", "המשך תיעוד"))
        alert.addButton(withTitle: tr("Stop and quit", "עצירה ויציאה"))
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        Task { await model.stopRecording(.quit); NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    // MARK: Menu bar

    /// The logo's speech bubble with its six bars, as a menu bar template image.
    static let markImage: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { @Sendable _ in
            let scale = 18.0 / 80.0
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: (x - 24) * scale, y: (y - 23) * scale) }
            let bubble = NSBezierPath()
            bubble.move(to: p(26, 34)); bubble.curve(to: p(36, 24), controlPoint1: p(26, 24), controlPoint2: p(26, 24))
            bubble.line(to: p(92, 24)); bubble.curve(to: p(102, 34), controlPoint1: p(102, 24), controlPoint2: p(102, 24))
            bubble.line(to: p(102, 76)); bubble.curve(to: p(92, 86), controlPoint1: p(102, 86), controlPoint2: p(102, 86))
            bubble.line(to: p(52, 86)); bubble.line(to: p(36, 102)); bubble.line(to: p(38, 86)); bubble.line(to: p(36, 86))
            bubble.curve(to: p(26, 76), controlPoint1: p(26, 86), controlPoint2: p(26, 86)); bubble.close()
            NSColor.black.setFill(); bubble.fill()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            for (x, top, bottom) in [(44.0, 50.0, 60.0), (52, 42, 68), (60, 35, 75), (68, 45, 65), (76, 39, 71), (84, 49, 61)] {
                let bar = NSBezierPath(); bar.move(to: p(x, top)); bar.line(to: p(x, bottom))
                bar.lineWidth = 5 * scale * 1.3; bar.lineCapStyle = .round; bar.stroke()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Meetsmith"
        return image
    }()

    private func updateStatus() {
        if status == nil { status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength); status?.button?.imagePosition = .imageLeading }
        let image = model.recording == nil ? Self.markImage : NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Meetsmith")
        image?.isTemplate = model.recording == nil
        status?.button?.image = image
        status?.button?.contentTintColor = model.recording == nil ? nil : NSColor(Theme.record)
        status?.button?.title = Self.statusTitle(model)
        status?.menu = Menus.status(self)
    }
    static func statusTitle(_ model: AppModel, now: Date = Date()) -> String {
        if model.recording != nil { return tr(" Recording", " מתעד") }
        guard model.settings.showInMenuBar, let next = model.agenda.current else { return "" }
        let title = next.title.count > 22 ? next.title.prefix(21) + "…" : next.title
        return " \(title), \(AgendaPlanner.remaining(next, now: now))"
    }

    @objc func newNote() { let note = Note(started: Date(), ended: Date()); model.change { try model.store.save(note) }; model.screen = .note(note.id); showWindow() }
    @objc func toggleRecording() { Task { await model.toggleRecording() } }
    @objc func toggleDictation() { Task { await model.toggleDictation() } }
    @objc func openSearch() { showWindow(); model.isSearching = true }
    @objc func openSettings() { model.screen = .settings; showWindow() }
    @objc func openHome() { model.screen = .home; showWindow() }
    @objc func goBack() { model.back() }
    @objc func joinEvent(_ item: NSMenuItem) { if let id = item.representedObject as? String, let event = model.events.first(where: { $0.id == id }) { Task { await model.startRecording(event: event, openLink: true) } } }
}

@MainActor enum Menus {
    private static func item(_ title: String, _ action: Selector?, _ key: String = "", _ target: AnyObject? = nil, _ flags: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target; item.keyEquivalentModifierMask = flags
        return item
    }
    private static func sub(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let holder = NSMenuItem(), menu = NSMenu(title: title)
        menu.userInterfaceLayoutDirection = L10n.isHebrew ? .rightToLeft : .leftToRight
        items.forEach(menu.addItem); holder.submenu = menu
        return holder
    }

    static func main(_ app: AppDelegate) -> NSMenu {
        let bar = NSMenu()
        bar.addItem(sub("Meetsmith", [item(tr("About Meetsmith", "על Meetsmith"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(), item(tr("Settings", "הגדרות"), #selector(AppDelegate.openSettings), ",", app), .separator(), item(tr("Hide Meetsmith", "הסתרת Meetsmith"), #selector(NSApplication.hide(_:)), "h"), item(tr("Quit", "יציאה"), #selector(NSApplication.terminate(_:)), "q")]))
        bar.addItem(sub(tr("File", "קובץ"), [item(tr("New note", "פתק חדש"), #selector(AppDelegate.newNote), "n", app), item(tr("Record or stop", "תיעוד או עצירה"), #selector(AppDelegate.toggleRecording), "r", app), .separator(), item(tr("Close window", "סגירת החלון"), #selector(NSWindow.performClose(_:)), "w")]))
        bar.addItem(sub(tr("Edit", "עריכה"), [item(tr("Undo", "ביטול"), Selector(("undo:")), "z"), item(tr("Redo", "ביצוע חוזר"), Selector(("redo:")), "z", nil, [.command, .shift]), .separator(), item(tr("Cut", "גזירה"), #selector(NSText.cut(_:)), "x"), item(tr("Copy", "העתקה"), #selector(NSText.copy(_:)), "c"), item(tr("Paste", "הדבקה"), #selector(NSText.paste(_:)), "v"), item(tr("Select all", "בחירת הכול"), #selector(NSText.selectAll(_:)), "a")]))
        bar.addItem(sub(tr("Go", "מעבר"), [item(tr("Home", "בית"), #selector(AppDelegate.openHome), "1", app), item(tr("Search", "חיפוש"), #selector(AppDelegate.openSearch), "k", app), item(tr("Back", "חזרה"), #selector(AppDelegate.goBack), "[", app)]))
        let windows = sub(tr("Window", "חלון"), [item(tr("Minimize", "מזעור"), #selector(NSWindow.performMiniaturize(_:)), "m"), item(tr("Zoom", "הגדלה"), #selector(NSWindow.performZoom(_:)))])
        bar.addItem(windows)
        NSApp.windowsMenu = windows.submenu
        return bar
    }

    static func status(_ app: AppDelegate) -> NSMenu {
        let menu = NSMenu(), model = app.model
        menu.userInterfaceLayoutDirection = L10n.isHebrew ? .rightToLeft : .leftToRight
        for entry in model.agenda.today.prefix(5) {
            let row = item("\(Clock.time(entry.event.start))  \(entry.event.title)", #selector(AppDelegate.joinEvent(_:)), "", app)
            row.representedObject = entry.event.id
            menu.addItem(row)
        }
        if !model.agenda.today.isEmpty { menu.addItem(.separator()) }
        menu.addItem(item(model.recording == nil ? tr("Record", "תיעוד") : tr("Stop recording", "עצירת התיעוד"), #selector(AppDelegate.toggleRecording), "", app))
        menu.addItem(item(tr("Dictation", "הכתבה"), #selector(AppDelegate.toggleDictation), "", app))
        menu.addItem(item(tr("New note", "פתק חדש"), #selector(AppDelegate.newNote), "", app))
        menu.addItem(.separator())
        menu.addItem(item(tr("Open Meetsmith", "פתיחת Meetsmith"), #selector(AppDelegate.openHome), "", app))
        menu.addItem(item(tr("Settings", "הגדרות"), #selector(AppDelegate.openSettings), "", app))
        menu.addItem(item(tr("Quit", "יציאה"), #selector(NSApplication.terminate(_:))))
        return menu
    }
}
