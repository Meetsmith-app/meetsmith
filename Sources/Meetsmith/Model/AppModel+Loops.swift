import AppKit
import MeetsmithCore
import Network

extension AppModel {
    /// Background work of a running app. Snapshots and tests never call this.
    func startLoops() {
        let info = Bundle.main.infoDictionary
        DiagnosticLog.shared.write("start \(Bundle.main.bundleIdentifier ?? "-") \(info?["CFBundleShortVersionString"] as? String ?? "-") at \(Bundle.main.bundlePath) mic=\(MicCapture.permission) systemAudio=\(SystemTapCapture.permission.map { "\($0)" } ?? "unknown") ax=\(services.windows.isTrusted) micPrompts=\(settings.micPrompts) cameraPrompts=\(settings.cameraPrompts) autoStart=\(settings.autoStart) verifyWithAX=\(settings.verifyWithAccessibility) echoCancellation=\(settings.echoCancellation) muted=[\(settings.mutedBundleIDs.sorted().joined(separator: ","))]")
        loops = [
            Task { [weak self] in while !Task.isCancelled { await self?.tick(); try? await Task.sleep(for: .seconds(1)) } },
            Task { [weak self] in while !Task.isCancelled { await self?.syncCalendar(); try? await Task.sleep(for: .seconds(CalendarSync.checkInterval)) } },
            Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: EventKitSource.changed).map({ _ in () }) { await self?.syncCalendar() }
            },
            Task { [weak self] in while !Task.isCancelled { try? await Task.sleep(for: .seconds(30)); await self?.prepareBriefs() } },
            Task { [weak self] in while !Task.isCancelled { try? await Task.sleep(for: .seconds(MeetingWindowCamera.interval)); await self?.photographMeeting() } },
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(300))
                while !Task.isCancelled { await self?.cleanUp(); try? await Task.sleep(for: .seconds(3600)) }
            },
        ]
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in let online = path.status == .satisfied; Task { @MainActor [weak self] in self?.networkChanged(online) } }
        monitor.start(queue: .global(qos: .utility))
        if settings.retentionActivatedAt == nil { settings.retentionActivatedAt = Date() }
        Task { await recoverAfterCrash() }
        Task { speechInstalled = await AppleSpeechEngine.isInstalled(locale: settings.transcriptLocale) }
    }

    private func networkChanged(_ online: Bool) {
        let returned = online && !isOnline
        isOnline = online
        guard returned else { return }
        for (id, state) in summaryStates { if case .failed(let reason) = state, reason == LLMError.offline.localizedDescription { Task { await summarize(noteID: id, templateID: settings.defaultTemplateID) } } }
    }

    func cleanUp(now: Date = Date()) async {
        let busy = Set([recording?.noteID].compactMap { $0 } + (screenNoteID.map { [$0] } ?? []))
        let removed = attempt { try store.applyRetention(settings.retention, activatedAt: settings.retentionActivatedAt ?? now, now: now, busyNoteIDs: busy) } ?? 0
        let purged = attempt { try store.purgeTrash(now: now) } ?? 0
        if removed + purged > 0 { reload() }
        if context.map({ now.timeIntervalSince($0.built) > 86400 }) ?? true { await rebuildContext(withModel: false) }
    }
    private var screenNoteID: String? { if case .note(let id) = screen { id } else { nil } }

    /// Sound from a run that ended badly, then notes that were left open.
    func recoverAfterCrash() async {
        let open = notes.filter { $0.ended == nil && $0.id != recording?.noteID && ((try? store.segments(noteID: $0.id).isEmpty) == false) }
        for var note in open {
            let last = ((try? store.segments(noteID: note.id)) ?? []).map(\.end).max() ?? 0
            note.ended = note.started.addingTimeInterval(last); note.recovered = true
            attempt { try store.save(note) }
        }
        var ids = open.map(\.id)
        if !AudioSpool.leftovers(in: store.spoolFolder).isEmpty, let key = attempt({ try AudioSpool.key(secrets: services.secrets) }) {
            ids += await RecordingController.recover(store: store, engine: services.speech, key: key, busyNoteID: recording?.noteID).filter { !ids.contains($0) }
        }
        guard !ids.isEmpty else { return }
        reload()
        notice = Notice(text: ids.count == 1 ? tr("An interrupted recording was recovered", "תיעוד שנקטע התאושש") : tr("\(ids.count) interrupted recordings were recovered", "\(ids.count) תיעודים שנקטעו התאוששו"))
        for id in ids where recording?.noteID != id { scheduleSummary(id) }
    }
}
