import CryptoKit
import Foundation

public struct RecordingUpdate: Sendable {
    public enum State: Sendable, Equatable { case idle, starting, recording, recovering, finishing, failed(String) }
    public enum Kind: Sendable { case state(State), partial(Channel, String), segments, level(Channel, Double), problem(Channel, String?), captureFailed(Channel, String) }
    public var noteID: String
    public var kind: Kind
}

/// One recording leg: two sources, two recognisers, one note.
public actor RecordingController {
    public struct Setup: Sendable {
        public var locale: String
        public var hints: [String]
        public var speakerForOthers: String?
        /// The user's name, written on every sentence from the microphone.
        public var myName: String
        /// Invitees, to turn names on meeting tiles into their names from the calendar.
        public var attendees: [Attendee]
        public init(locale: String, hints: [String] = [], speakerForOthers: String? = nil, myName: String = "", attendees: [Attendee] = []) {
            self.locale = locale; self.hints = hints; self.speakerForOthers = speakerForOthers; self.myName = myName; self.attendees = attendees
        }
    }

    private let store: Store
    private let engine: any SpeechEngine
    private let key: SymmetricKey
    private let sources: [any ChannelCapture]
    private let sleeper: any Sleeper
    private let update: @Sendable (RecordingUpdate) -> Void

    private var pipelines: [Channel: ChannelPipeline] = [:]
    private var supervisors: [Channel: CaptureSupervisor] = [:]
    private var feeds: [Channel: AsyncStream<AudioChunk>.Continuation] = [:]
    private var pumps: [Task<Void, Never>] = []
    private var writer: Task<Void, Never>?
    private var outputs: AsyncStream<ChannelPipeline.Output>.Continuation?
    private var statuses: [Channel: CaptureSupervisor.Status] = [:]
    private var setup = Setup(locale: L10n.language.speechLocale)
    private var noteID = ""
    private var offset = 0.0
    private var micSilence = DigitalSilenceWatch()
    private var speakers = SpeakerTimeline()
    private var noteStarted = Date()

    public private(set) var state = RecordingUpdate.State.idle
    public private(set) var isOffRecord = false
    public private(set) var isMicMuted = false
    public private(set) var lastSpeech: Date?
    /// Seconds of speech transcribed from the system channel.
    public private(set) var systemSpeech = 0.0
    public private(set) var activeSpeaker: String?

    public init(store: Store, engine: any SpeechEngine, key: SymmetricKey, sources: [any ChannelCapture], sleeper: any Sleeper = RealSleeper(), update: @escaping @Sendable (RecordingUpdate) -> Void) {
        self.store = store; self.engine = engine; self.key = key; self.sources = sources; self.sleeper = sleeper; self.update = update
    }

    private func send(_ kind: RecordingUpdate.Kind) { update(RecordingUpdate(noteID: noteID, kind: kind)) }
    private func move(_ next: RecordingUpdate.State) { if state != next { state = next; send(.state(next)) } }

    /// `offset` is the number of seconds since the note began, so a resumed note shows its gap.
    public func start(note: Note, setup: Setup, now: Date = Date()) async throws {
        guard state == .idle || { if case .failed = state { true } else { false } }() else { throw SpeechError.failed(tr("A recording is already running", "כבר יש תיעוד פעיל")) }
        self.setup = setup
        noteID = note.id
        noteStarted = note.started; speakers = SpeakerTimeline()
        offset = max(0, now.timeIntervalSince(note.started))
        isOffRecord = false; isMicMuted = false; systemSpeech = 0; lastSpeech = nil; statuses = [:]; micSilence = DigitalSilenceWatch()
        move(.starting)
        let begin = ContinuousClock.now
        let clock: @Sendable () -> Double = { let d = ContinuousClock.now - begin; return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18 }
        let (events, outputs) = AsyncStream<ChannelPipeline.Output>.makeStream()
        self.outputs = outputs
        writer = Task { for await event in events { self.handle(event) } }

        do {
            for source in sources {
                let channel = source.channel
                let info = AudioSpool.Info(noteID: note.id, channel: channel, offset: offset, locale: setup.locale)
                let pipeline = ChannelPipeline(info: info, engine: engine, spool: try AudioSpool(folder: store.spoolFolder, info: info, key: key),
                                               configuration: .init(locale: setup.locale, hints: setup.hints)) { outputs.yield($0) }
                pipelines[channel] = pipeline
                let (chunks, feed) = AsyncStream<AudioChunk>.makeStream()
                feeds[channel] = feed
                pumps.append(Task { await pipeline.start(); for await chunk in chunks { await self.pass(chunk, channel: channel, to: pipeline) } })
                supervisors[channel] = CaptureSupervisor(source: source, sleeper: sleeper, clock: clock, deliver: { feed.yield($0) }, report: { status in Task { await self.captureChanged(channel, status) } })
            }
        } catch { await stop(); move(.failed(error.localizedDescription)); throw error }

        // Side by side: a permission dialog for one source must not hold back the other.
        let opening = supervisors.values.map { supervisor in Task { await supervisor.run() } }
        var opened = false
        for task in opening { if await task.value { opened = true } }
        guard state == .starting || state == .recovering || state == .recording else { return } // stopped while opening
        guard opened else {
            let reasons = statuses.values.compactMap { if case .failed(let reason) = $0 { reason } else { nil } }
            await stop()
            let reason = reasons.first ?? CaptureError.noDevice.localizedDescription
            move(.failed(reason))
            throw CaptureError.system(reason)
        }
        move(.recording)
    }

    private func pass(_ chunk: AudioChunk, channel: Channel, to pipeline: ChannelPipeline) async {
        // Silence instead of sound: the words never reach the recogniser, the backup file or the database, and time stays aligned.
        let hidden = isOffRecord || (channel == .me && isMicMuted)
        await pipeline.append(hidden ? chunk.silenced : chunk)
        if channel == .me, !hidden {
            switch micSilence.add(chunk.samples, rate: AudioChunk.rate) {
            case .blocked: send(.problem(.me, DigitalSilenceWatch.message))
            case .cleared: send(.problem(.me, nil))
            case .none: break
            }
        }
        if Int(chunk.time * 10) % 3 == 0 { send(.level(channel, hidden ? 0 : chunk.level)) }
    }

    private func captureChanged(_ channel: Channel, _ status: CaptureSupervisor.Status) {
        statuses[channel] = status
        switch status {
        case .recovering: if state == .recording { move(.recovering) }
        case .failed(let reason): send(.captureFailed(channel, reason)); settleState()
        case .running: settleState()
        default: break
        }
    }

    private func settleState() {
        guard state == .recovering || state == .recording else { return }
        if statuses.values.contains(where: { if case .recovering = $0 { true } else { false } }) { return }
        if statuses.values.contains(.running) { move(.recording) } else if statuses.count == sources.count, statuses.values.allSatisfy({ if case .failed = $0 { true } else { false } }) { move(.failed(tr("No audio from any source", "אין קול מאף מקור"))) }
    }

    private func handle(_ event: ChannelPipeline.Output) {
        switch event {
        case .partial(let channel, let text):
            if !text.isEmpty { lastSpeech = Date() }
            send(.partial(channel, isOffRecord ? "" : text))
        case .segments(let segments):
            lastSpeech = Date()
            do { try save(segments); send(.segments) } catch { send(.problem(segments.first?.channel ?? .others, tr("Saving the transcript failed: \(error.localizedDescription)", "שמירת התמלול נכשלה: \(error.localizedDescription)"))) }
        case .trouble(let channel, let reason): send(.problem(channel, reason))
        case .healthy(let channel): send(.problem(channel, nil))
        }
    }

    /// Both orders are handled: the echo may be final before or after the original.
    private func save(_ segments: [Segment]) throws {
        let existing = try store.segments(noteID: noteID)
        for var segment in segments {
            if segment.channel == .me {
                if existing.contains(where: { EchoFilter.isEcho(mic: segment, of: $0) }) { continue }
                if !setup.myName.isEmpty { segment.speaker = setup.myName }
            } else {
                segment.speaker = speakers.speaker(from: segment.start, to: segment.end) ?? setup.speakerForOthers
                systemSpeech += segment.end - segment.start
                for echo in existing where EchoFilter.isEcho(mic: echo, of: segment) { try store.deleteSegment(echo.id) }
            }
            try store.add([segment])
        }
    }

    public func setOffRecord(_ on: Bool) { isOffRecord = on }
    public func setMicMuted(_ muted: Bool) { isMicMuted = muted }
    /// The name a meeting tile shows as speaking at `date`. The user's own name is left out: their words come from the microphone.
    public func setActiveSpeaker(_ name: String?, at date: Date = Date()) {
        activeSpeaker = name
        guard let name, let other = AttendeeMatcher.name(for: name, attendees: setup.attendees, myName: setup.myName) else { return }
        speakers.add(other, at: date.timeIntervalSince(noteStarted))
    }
    public func checkSources() async { for supervisor in supervisors.values { await supervisor.checkAlive() } }

    /// The microphone is released first; the last words are written before this returns.
    /// Returns false when part of the sound still waits in the encrypted backup.
    @discardableResult
    public func stop() async -> Bool {
        guard state != .idle, state != .finishing else { return true }
        move(.finishing)
        for supervisor in supervisors.values { await supervisor.close() }
        for feed in feeds.values { feed.finish() }
        for pump in pumps { await pump.value }
        let finishing = pipelines.values.map { pipeline in Task { await pipeline.finish() } }
        var complete = true
        for task in finishing { if await !task.value { complete = false } }
        outputs?.finish()
        await writer?.value
        pipelines = [:]; supervisors = [:]; feeds = [:]; pumps = []; outputs = nil; writer = nil; activeSpeaker = nil
        move(.idle)
        return complete
    }

    // MARK: After a crash

    /// Transcribes sound that an earlier run left behind. Returns the notes that gained text.
    public static func recover(store: Store, engine: any SpeechEngine, key: SymmetricKey, busyNoteID: String? = nil) async -> [String] {
        var recovered: [String] = []
        for file in AudioSpool.leftovers(in: store.spoolFolder) {
            guard let (info, chunks) = try? AudioSpool.read(file, key: key), info.noteID != busyNoteID else { continue }
            guard let note = try? store.note(info.noteID), !chunks.isEmpty else { try? FileManager.default.removeItem(at: file); continue }
            let known = ((try? store.segments(noteID: note.id)) ?? []).filter { $0.channel == info.channel && $0.start >= info.offset }
            let settled = (known.map(\.end).max() ?? info.offset) - info.offset
            let todo = chunks.filter { $0.time >= settled - 0.05 }
            let collector = Collector()
            guard let spool = try? AudioSpool(folder: store.spoolFolder.appending(path: "work"), info: info, key: key) else { continue }
            var configuration = ChannelPipeline.Configuration(locale: info.locale, hints: (try? store.spellingHints(event: note.event)) ?? [])
            configuration.retryDelays = [1]
            configuration.stallTimeout = .infinity // replay runs faster than real time
            let pipeline = ChannelPipeline(info: info, engine: engine, spool: spool, configuration: configuration) { if case .segments(let items) = $0 { collector.add(items) } }
            await pipeline.start()
            for chunk in todo { await pipeline.append(chunk) }
            let complete = await pipeline.finish()
            spool.remove()
            guard complete else { continue } // try again at the next start
            let others = ((try? store.segments(noteID: note.id)) ?? []).filter { $0.channel == .others }
            let fresh = collector.items.filter { item in !others.contains { EchoFilter.isEcho(mic: item, of: $0) } }
            do {
                try store.add(fresh)
                var updated = note
                updated.recovered = true
                updated.ended = max(note.ended ?? .distantPast, note.started.addingTimeInterval(info.offset + (chunks.last.map { $0.time + $0.duration } ?? 0)))
                try store.save(updated)
                try FileManager.default.removeItem(at: file)
                if !recovered.contains(note.id) { recovered.append(note.id) }
            } catch { continue }
        }
        return recovered
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [Segment] = []
        func add(_ more: [Segment]) { lock.withLock { stored += more } }
        var items: [Segment] { lock.withLock { stored } }
    }
}
