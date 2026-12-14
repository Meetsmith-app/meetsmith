import Foundation
import Testing
@testable import MeetsmithCore

@Suite struct AudioTests {
    private let words = (0..<12).map { "מילה\($0)" }
    private func info(_ note: Note, _ channel: Channel = .others) -> AudioSpool.Info { .init(noteID: note.id, channel: channel, offset: 0, locale: "he_IL") }

    @Test func f17_failureRefillsTheGapWithoutDuplicates() async throws {
        let store = try freshStore(), note = try makeNote(store, "א"), engine = ScriptedSpeech(words, failAfter: [3, 2]), out = Recorder<[Segment]>()
        let spool = try AudioSpool(folder: store.spoolFolder, info: info(note), key: testKey)
        var configuration = ChannelPipeline.Configuration(locale: "he_IL"); configuration.retryDelays = [0.05, 0.05]
        let pipeline = ChannelPipeline(info: info(note), engine: engine, spool: spool, configuration: configuration) { if case .segments(let items) = $0 { out.add(items) } }
        await pipeline.start()
        for index in words.indices { for part in 0..<10 { await pipeline.append(AudioChunk(time: Double(index) + Double(part) / 10, samples: Array(wordAudio(index).prefix(1600)))) } }
        #expect(await pipeline.finish())
        let all = out.items.flatMap { $0 }
        #expect(all.flatMap { $0.text.split(separator: " ").map(String.init) } == words)
        #expect(all.map(\.start) == all.map(\.start).sorted() && engine.sessionCount >= 3)
        #expect(zip(all, words.indices).allSatisfy { abs($0.start - Double($1)) < 0.15 })
        #expect(!FileManager.default.fileExists(atPath: spool.file.path))
    }

    @Test func f17_silentEngineIsReplacedAfterTimeout() async throws {
        let store = try freshStore(), note = try makeNote(store, "א"), engine = ScriptedSpeech(words, silentSessions: 1), out = Recorder<[Segment]>()
        var configuration = ChannelPipeline.Configuration(locale: "he_IL"); configuration.stallTimeout = 0.1
        #expect(ChannelPipeline.Configuration(locale: "he_IL").stallTimeout == 15)
        let pipeline = ChannelPipeline(info: info(note), engine: engine, spool: try AudioSpool(folder: store.spoolFolder, info: info(note), key: testKey), configuration: configuration) { if case .segments(let items) = $0 { out.add(items) } }
        await pipeline.start()
        await pipeline.append(AudioChunk(time: 0, samples: wordAudio(0)))
        try await Task.sleep(for: .milliseconds(150))
        await pipeline.append(AudioChunk(time: 1, samples: wordAudio(1)))
        #expect(await pipeline.finish())
        #expect(out.items.flatMap { $0 }.map(\.text).joined(separator: " ") == "מילה0 מילה1")
    }

    @Test func f17_splitByPauses() {
        func word(_ text: String, _ start: Double) -> SpokenWord { SpokenWord(text, start, start + 0.3) }
        #expect(SegmentSplitter.split([word("א", 0), word("ב", 0.4), word("ג", 2)]).map(\.count) == [2, 1])
        let long = (0..<100).map { word("מ", Double($0) * 0.4 + ($0 >= 30 ? 0.5 : 0)) }
        let parts = SegmentSplitter.split(long)
        #expect(parts.flatMap { $0 } == long && parts.allSatisfy { ($0.last?.end ?? 0) - ($0.first?.start ?? 0) <= SegmentSplitter.longest } && parts[0].count == 30)
    }

    @Test func f11_supervisorRetriesThenRecovers() async {
        let naps = Recorder<TimeInterval>(), statuses = Recorder<CaptureSupervisor.Status>(), source = FakeCapture(.me, failures: 5)
        let supervisor = CaptureSupervisor(source: source, sleeper: InstantSleeper(log: naps), clock: { 0 }, deliver: { _ in }, report: { statuses.add($0) })
        #expect(await supervisor.run() && source.openCount == 6)
        #expect(naps.items == [0.2, 0.2, 1, 3, 8])
        #expect(statuses.items.contains(.recovering(3)) && statuses.items.last == .running)
        #expect(CaptureSupervisor.retryDelays.count == 5 && CaptureSupervisor.retryDelays.first == 1 && CaptureSupervisor.retryDelays.last == 30)
        let dead = FakeCapture(.me, failures: 99)
        #expect(await !CaptureSupervisor(source: dead, sleeper: InstantSleeper(log: naps), clock: { 0 }, deliver: { _ in }, report: { _ in }).run() && dead.openCount == 8)
        let denied = FakeCapture(.me, failures: 99, error: .permissionDenied(.me))
        #expect(await !CaptureSupervisor(source: denied, sleeper: InstantSleeper(log: naps), clock: { 0 }, deliver: { _ in }, report: { _ in }).run() && denied.openCount == 1)
    }

    @Test func f11_silentSourceIsReopenedAfterThirtySeconds() async {
        let time = Recorder<Double>(), source = FakeCapture(.others)
        let supervisor = CaptureSupervisor(source: source, sleeper: InstantSleeper(log: Recorder()), clock: { time.items.last ?? 0 }, deliver: { _ in }, report: { _ in })
        await supervisor.run()
        time.add(29); await supervisor.checkAlive(); #expect(source.openCount == 1)
        time.add(31); await supervisor.checkAlive(); #expect(source.openCount == 2)
    }

    @Test func f11_chunksAre100msAndGapsStayVisible() {
        var chunker = Chunker()
        let first = chunker.add([Int16](repeating: 1, count: 4000), now: 0.25)
        #expect(first.map(\.samples.count) == [1600, 1600] && first.map(\.time) == [0, 0.1])
        let second = chunker.add([Int16](repeating: 1, count: 800), now: 0.3)
        #expect(second.count == 1 && abs(second[0].time - 0.2) < 1e-9)
        let late = chunker.add([Int16](repeating: 1, count: 1600), now: 5.1)
        #expect(abs(late[0].time - 5) < 1e-9)
    }

    private func controller(_ store: Store, _ engine: any SpeechEngine, _ sources: [any ChannelCapture], _ log: Recorder<RecordingUpdate> = Recorder()) -> RecordingController {
        RecordingController(store: store, engine: engine, key: testKey, sources: sources, sleeper: InstantSleeper(log: Recorder())) { log.add($0) }
    }

    @Test func f11_f19_twoChannelsAndUnplugStayInOneNote() async throws {
        let store = try freshStore(), note = Note(started: Date()); try store.save(note)
        let mic = FakeCapture(.me), system = FakeCapture(.others), engine = ScriptedSpeech(words)
        let recorder = controller(store, engine, [mic, system])
        try await recorder.start(note: note, setup: .init(locale: "he_IL", speakerForOthers: "דנה"))
        mic.play(wordAudio(0)); system.play(wordAudio(1))
        #expect(await waitUntil { (try? store.segments(noteID: note.id).count) == 2 })
        mic.unplug()
        #expect(await waitUntil { mic.openCount == 2 })
        try await Task.sleep(for: .milliseconds(50))
        mic.play(wordAudio(2))
        #expect(await recorder.stop())
        let segments = try store.segments(noteID: note.id)
        #expect(segments.filter { $0.channel == .me }.map(\.text) == ["מילה0", "מילה2"])
        #expect(segments.filter { $0.channel == .others }.map(\.speakerLabel) == ["דנה"])
        #expect(AudioSpool.leftovers(in: store.spoolFolder).isEmpty)
    }

    @Test func f19_echoOfSpeakersIsDropped() async throws {
        func seg(_ channel: Channel, _ start: Double, _ text: String) -> Segment { Segment(noteID: "n", channel: channel, start: start, end: start + 3, text: text) }
        let original = seg(.others, 10, "אנחנו צריכים לסגור את התקציב עד יום חמישי")
        #expect(EchoFilter.isEcho(mic: seg(.me, 10.4, "צריכים לסגור את תקציב עד יום חמישי"), of: original))
        #expect(!EchoFilter.isEcho(mic: seg(.me, 40, original.text), of: original))
        #expect(!EchoFilter.isEcho(mic: seg(.me, 10, "אני חושב שזה מוקדם מדי בשבילנו"), of: original))
        let store = try freshStore(), note = Note(started: Date()); try store.save(note)
        let mic = FakeCapture(.me), system = FakeCapture(.others), recorder = controller(store, ScriptedSpeech(["אותו משפט בדיוק כאן"]), [mic, system])
        try await recorder.start(note: note, setup: .init(locale: "he_IL"))
        mic.play(wordAudio(0)); system.play(wordAudio(0))
        await recorder.stop()
        #expect(try store.segments(noteID: note.id).map(\.channel) == [.others])
    }

    @Test func f13_resumeKeepsOneNoteWithVisibleGap() async throws {
        let store = try freshStore(), start = Date(), note = Note(started: start); try store.save(note)
        let mic = FakeCapture(.me), recorder = controller(store, ScriptedSpeech(words), [mic])
        try await recorder.start(note: note, setup: .init(locale: "he_IL"), now: start)
        mic.play(wordAudio(0)); await recorder.stop()
        try await recorder.start(note: note, setup: .init(locale: "he_IL"), now: start.addingTimeInterval(300))
        mic.play(wordAudio(1)); await recorder.stop()
        let segments = try store.segments(noteID: note.id)
        #expect(try store.notes().count == 1 && segments.count == 2 && segments[1].start - segments[0].end > 290)
    }

    @Test func f42_offRecordLeavesNoTrace() async throws {
        let store = try freshStore(), note = Note(started: Date()); try store.save(note)
        let mic = FakeCapture(.me), recorder = controller(store, ScriptedSpeech(words), [mic])
        try await recorder.start(note: note, setup: .init(locale: "he_IL"))
        mic.play(wordAudio(0))
        #expect(await waitUntil { (try? store.segments(noteID: note.id).count) == 1 })
        await recorder.setOffRecord(true)
        mic.play(wordAudio(1)); mic.play(wordAudio(2)); try await Task.sleep(for: .milliseconds(100))
        for file in AudioSpool.leftovers(in: store.spoolFolder) {
            let samples = try AudioSpool.read(file, key: testKey).chunks.flatMap(\.samples)
            #expect(!samples.contains(2000) && !samples.contains(3000))
        }
        await recorder.setOffRecord(false)
        mic.play(wordAudio(3)); await recorder.stop()
        #expect(try store.segments(noteID: note.id).map(\.text) == ["מילה0", "מילה3"])
        #expect(try store.search("מילה1").isEmpty)
    }

    @Test func f15_muteSyncSilencesOnlyTheMicrophone() async throws {
        let store = try freshStore(), note = Note(started: Date()); try store.save(note)
        let mic = FakeCapture(.me), system = FakeCapture(.others), recorder = controller(store, ScriptedSpeech(words), [mic, system])
        try await recorder.start(note: note, setup: .init(locale: "he_IL"))
        await recorder.setMicMuted(true)
        mic.play(wordAudio(0)); system.play(wordAudio(1)); await recorder.stop()
        #expect(try store.segments(noteID: note.id).map(\.channel) == [.others])
    }

    @Test func f38_soundSurvivesACrashAndIsEncrypted() async throws {
        let store = try freshStore(), note = try makeNote(store, "נפלה")
        let spool = try AudioSpool(folder: store.spoolFolder, info: info(note), key: testKey)
        for index in 0..<4 { try spool.append(AudioChunk(time: Double(index), samples: wordAudio(index))) }
        spool.close()
        try store.add([Segment(noteID: note.id, channel: .others, start: 0, end: 1, text: "מילה0")]) // written before the crash
        let raw = try Data(contentsOf: spool.file)
        #expect(raw.range(of: wordAudio(1).prefix(64).withUnsafeBytes { Data($0) }) == nil)
        let handle = try FileHandle(forWritingTo: spool.file); try handle.truncate(atOffset: UInt64(raw.count - 9)); try handle.close() // torn last record
        #expect(await RecordingController.recover(store: store, engine: ScriptedSpeech([], refuse: 99), key: testKey).isEmpty)
        #expect(AudioSpool.leftovers(in: store.spoolFolder).count == 1) // nothing is lost while there is no recogniser
        #expect(await RecordingController.recover(store: store, engine: ScriptedSpeech(words), key: testKey) == [note.id])
        #expect(try store.segments(noteID: note.id).flatMap { $0.text.split(separator: " ") } == ["מילה0", "מילה1", "מילה2"])
        #expect(try store.note(note.id)?.recovered == true && AudioSpool.leftovers(in: store.spoolFolder).isEmpty)
    }

    @Test func f37_noMicrophoneStillRecordsOthers() async throws {
        let store = try freshStore(), note = Note(started: Date()); try store.save(note)
        let mic = FakeCapture(.me, failures: 9, error: .permissionDenied(.me)), system = FakeCapture(.others), log = Recorder<RecordingUpdate>()
        let recorder = controller(store, ScriptedSpeech(words), [mic, system], log)
        try await recorder.start(note: note, setup: .init(locale: "he_IL"))
        system.play(wordAudio(0)); await recorder.stop()
        #expect(try store.segments(noteID: note.id).count == 1)
        #expect(log.items.contains { if case .captureFailed(.me, let reason) = $0.kind { reason.contains("מיקרופון") } else { false } })
        let none = controller(store, ScriptedSpeech(words), [FakeCapture(.me, failures: 9, error: .permissionDenied(.me)), FakeCapture(.others, failures: 9, error: .permissionDenied(.others))])
        await #expect(throws: CaptureError.self) { try await none.start(note: note, setup: .init(locale: "he_IL")) }
    }
}
