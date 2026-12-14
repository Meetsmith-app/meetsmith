import AppKit
import MeetsmithCore
import SwiftUI

/// A small window above every app and Space that never takes the keyboard.
@MainActor final class FloatingPanel {
    enum Place { case topRight, right, bottom }
    private let panel: NSPanel
    private let place: Place

    init<Content: View>(_ place: Place, _ content: Content) {
        self.place = place
        panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        // Meetsmith's own windows stay out of screen sharing.
        panel.sharingType = .none
        let host = NSHostingView(rootView: content)
        host.sizingOptions = [.preferredContentSize]
        panel.contentView = host
    }

    var isVisible: Bool { panel.isVisible }
    /// The size used when SwiftUI reports none yet. A panel too big for a moment is better than no panel.
    var fallback = CGSize(width: 340, height: 150)

    func show() {
        guard !panel.isVisible else { return }
        if !fit(minHeight: 0) { place(fallback) }
        panel.orderFrontRegardless()
        DiagnosticLog.shared.write("panel show frame=\(Int(panel.frame.width))x\(Int(panel.frame.height)) at \(Int(panel.frame.minX)),\(Int(panel.frame.minY)) visible=\(panel.isVisible) onScreen=\(panel.occlusionState.contains(.visible))")
    }
    /// Shows the panel only once its content has been drawn. The empty state is 1 point high, and showing it would leave an invisible strip instead of the offer.
    func showWhenDrawn() {
        guard !panel.isVisible, fit(minHeight: 8) else { return }
        panel.orderFrontRegardless()
    }
    /// The content may change while the panel is open (an offer turns into a countdown), so the size is measured again.
    func refit() { if panel.isVisible { _ = fit(minHeight: 8) } }
    private func fit(minHeight: CGFloat) -> Bool {
        guard let host = panel.contentView, let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return false }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        guard size.height > minHeight, size.width > 10 else { DiagnosticLog.shared.write("panel measured \(Int(size.width))x\(Int(size.height))"); return false }
        panel.setFrame(CGRect(origin: Self.origin(place, size: size, in: area), size: size), display: true)
        return true
    }
    private func place(_ size: CGSize) {
        guard let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        panel.setFrame(CGRect(origin: Self.origin(place, size: size, in: area), size: size), display: true)
    }
    func hide() { panel.orderOut(nil) }

    /// Meeting apps keep their leave button in the top corner or at the bottom, so panels start below the first 96 points.
    static func origin(_ place: Place, size: CGSize, in area: CGRect) -> CGPoint {
        switch place {
        case .topRight: CGPoint(x: area.maxX - size.width - 14, y: area.maxY - size.height - 96)
        case .right: CGPoint(x: area.maxX - size.width - 10, y: area.midY - size.height / 2)
        case .bottom: CGPoint(x: area.midX - size.width / 2, y: area.minY + 90)
        }
    }
}

struct PromptView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        SwiftUI.Group {
            switch model.prompt {
            case .calendar(let item): calendar(item.event)
            case .mic(let app, let event): offer(app, event)
            case .camera(let app, let event): cameraOffer(app, event)
            case .countdown(let app, let event, let seconds): countdown(app, event, seconds)
            case nil: Color.clear.frame(width: 1, height: 1)
            }
        }.frame(width: 340).background(Theme.surface, in: .rect(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line)).localized()
    }

    private func shell<Actions: View>(_ title: String, _ text: String, tint: Color, @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 12) {
            Capsule().fill(tint).frame(width: 4)
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading); Text(text.rtl).font(.system(size: 12)).foregroundStyle(Theme.muted) }
                HStack(spacing: 6) { actions() }
            }
        }.padding(14).fixedSize(horizontal: false, vertical: true)
    }
    private func close() { model.coordinator.dismissPrompt(); model.prompt = nil }

    private func calendar(_ event: CalendarEvent) -> some View {
        shell(event.title, [Clock.time(event.start) + "–" + Clock.time(event.end), event.link?.platform.label ?? ""].filter { !$0.isEmpty }.joined(separator: " \u{200F}· "), tint: Theme.accent) {
            Button(event.link == nil ? tr("Record", "תיעוד") : tr("Join and record", "הצטרפות ותיעוד")) { Task { await model.startRecording(event: event, openLink: true) } }.buttonStyle(FilledButton())
            Menu(tr("More", "עוד")) {
                if let link = event.link, let url = URL(string: link.url) { Button(tr("Join without recording", "הצטרפות בלי תיעוד")) { NSWorkspace.shared.open(url); close() } }
                Button(tr("Record without joining", "תיעוד בלי הצטרפות")) { Task { await model.startRecording(event: event) } }
                Button(tr("Read the brief", "קריאת התדריך")) { close(); model.screen = .home; model.showWindow(); Task { await model.makeBrief(event) } }
                Divider()
                Button(tr("No suggestions from the calendar", "בלי הצעות מהיומן")) { model.settings.calendarPrompts = false; close() }
            }.menuStyle(.borderlessButton).fixedSize()
            Spacer()
            IconButton(symbol: "xmark", label: tr("Close", "סגירה")) { close() }
        }
    }
    private func offer(_ app: MeetingApp, _ event: CalendarEvent?) -> some View {
        shell(event?.title ?? tr("Meeting in \(app.name)", "פגישה ב-\(app.name)"), event == nil ? tr("Your microphone turned on. Record?", "המיקרופון נפתח. לתעד?") : tr("Opened in \(app.name). Record?", "נפתחה ב-\(app.name). לתעד?"), tint: Theme.mine) {
            Button(tr("Record", "תיעוד")) { Task { await model.startRecording(event: event, app: app) } }.buttonStyle(FilledButton())
            Button(tr("Not now", "לא עכשיו")) { close() }.buttonStyle(QuietButton())
            Spacer()
            Menu { Button(tr("Don't suggest in \(app.name)", "לא להציע ב-\(app.name)")) { model.settings.mutedBundleIDs.insert(app.bundleID); close() }; Button(tr("No microphone suggestions", "בלי הצעות לפי מיקרופון")) { model.settings.micPrompts = false; close() } } label: { Image(systemName: "ellipsis").frame(width: 26, height: 26) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("Options", "אפשרויות"))
        }
    }
    private func cameraOffer(_ app: MeetingApp?, _ event: CalendarEvent?) -> some View {
        shell(event?.title ?? app.map { tr("Meeting in \($0.name)", "פגישה ב-\($0.name)") } ?? tr("New meeting", "פגישה חדשה"), tr("Your camera turned on. Record?", "המצלמה נפתחה. לתעד?"), tint: Theme.mine) {
            Button(tr("Record", "תיעוד")) { Task { await model.startRecording(event: event, app: app) } }.buttonStyle(FilledButton())
            Button(tr("Not now", "לא עכשיו")) { close() }.buttonStyle(QuietButton())
            Spacer()
            Menu { Button(tr("No camera suggestions", "בלי הצעות לפי מצלמה")) { model.settings.cameraPrompts = false; close() } } label: { Image(systemName: "ellipsis").frame(width: 26, height: 26) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("Options", "אפשרויות"))
        }
    }
    private func countdown(_ app: MeetingApp, _ event: CalendarEvent?, _ seconds: Int) -> some View {
        shell(event?.title ?? tr("Meeting in \(app.name)", "פגישה ב-\(app.name)"), tr("Recording starts in \(seconds)", "התיעוד מתחיל בעוד \(seconds)"), tint: Theme.record) {
            Button(tr("Cancel", "ביטול")) { close() }.buttonStyle(QuietButton())
            Button(tr("Start now", "להתחיל עכשיו")) { Task { await model.startRecording(event: event, app: app) } }.buttonStyle(FilledButton())
        }
    }
}

/// Always on screen while recording; there is no setting that hides it.
struct PillView: View {
    @Environment(AppModel.self) private var model
    @State private var open = false
    var body: some View {
        if let live = model.recording {
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 7) {
                    Circle().fill(live.offRecord ? Theme.muted : Theme.record).frame(width: 8, height: 8)
                    LevelMeter(level: live.offRecord ? 0 : max(live.level[.me] ?? 0, live.level[.others] ?? 0), height: 18)
                    TimelineView(.periodic(from: live.began, by: 1)) { Text(Clock.offset(max(0, $0.date.timeIntervalSince(live.began)))).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(Theme.ink) }
                    IconButton(symbol: "stop.fill", label: tr("Stop recording", "עצירת התיעוד"), tint: Theme.record) { Task { await model.stopRecording() } }
                    IconButton(symbol: open ? "chevron.right" : "chevron.left", label: open ? tr("Close", "סגירה") : tr("What's being said now", "מה נאמר עכשיו")) { open.toggle() }
                }.frame(width: 44)
                if open {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(live.lastLine.isEmpty ? tr("No speech heard yet", "עוד לא נשמע דיבור") : live.lastLine).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(5).frame(maxWidth: .infinity, alignment: .leading)
                        HStack { Button(tr("Ask", "שאלה")) { model.openChat(scope: .note(live.noteID)); model.screen = .chat; model.showWindow() }.buttonStyle(QuietButton()); Button(tr("Note", "הפתק")) { model.screen = .note(live.noteID); model.showWindow() }.buttonStyle(QuietButton()) }
                    }.frame(width: 220).padding(.vertical, 4)
                }
            }.padding(.vertical, 10).padding(.horizontal, 5).background(Theme.surface, in: .rect(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.line)).localized()
        } else { Color.clear.frame(width: 1, height: 1) }
    }
}

struct DictationView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Theme.record).frame(width: 8, height: 8)
            switch model.dictation {
            case .listening(let text): Text(text.isEmpty ? tr("Listening", "מקשיב") : text).lineLimit(2)
            case .writing: Text(tr("Writing", "כותב"))
            case .idle: EmptyView()
            }
        }.font(.system(size: 14)).foregroundStyle(Theme.ink).padding(.horizontal, 16).padding(.vertical, 11).frame(width: 380, alignment: .leading).background(Theme.surface, in: .capsule).overlay(Capsule().stroke(Theme.line)).localized()
    }
}
