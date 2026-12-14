import Foundation

/// Turns the sound of one channel into segments. If the recogniser fails or goes quiet, a new one gets the sound again from the last
/// final result, read back from the spool, so there is no hole and nothing is written twice.
public actor ChannelPipeline {
    public struct Configuration: Sendable {
        public var locale: String
        public var hints: [String]
        public var stallTimeout: TimeInterval = 15
        public var retryDelays: [TimeInterval] = [1, 2, 5, 15, 30]
        public init(locale: String, hints: [String] = []) { self.locale = locale; self.hints = hints }
    }
    public enum Output: Sendable { case partial(Channel, String), segments([Segment]), trouble(Channel, String), healthy(Channel) }

    public let info: AudioSpool.Info
    private let engine: any SpeechEngine
    private let spool: AudioSpool
    private let configuration: Configuration
    private let output: @Sendable (Output) -> Void

    private var session: (any SpeechSession)?
    private var reader: Task<Void, Never>?
    private var generation = 0
    private var restarting = false
    private var closing = false
    /// Recording time up to which text is final.
    private var settled = 0.0
    private var lastTime = 0.0
    /// Maps seconds of fed sound to the recording clock across gaps and restarts.
    private var anchors: [(fed: Double, real: Double)] = []
    private var fed = 0.0
    private var loudSince: Date?
    private var lastAnswer = Date()
    private var failure: (any Error)?

    public init(info: AudioSpool.Info, engine: any SpeechEngine, spool: AudioSpool, configuration: Configuration, output: @escaping @Sendable (Output) -> Void) {
        self.info = info; self.engine = engine; self.spool = spool; self.configuration = configuration; self.output = output
    }

    public func start() async {
        if session == nil, !restarting { await restart() }
    }

    public func append(_ chunk: AudioChunk) async {
        do { try spool.append(chunk) } catch { output(.trouble(info.channel, tr("The audio backup wasn't saved: \(error.localizedDescription)", "הגיבוי של הקול לא נשמר: \(error.localizedDescription)"))) }
        lastTime = max(lastTime, chunk.time + chunk.duration)
        guard let session, !restarting else { return } // the spool will replay it
        push(chunk, to: session)
        if chunk.level > 0.01 { if loudSince == nil { loudSince = Date() } } else if loudSince == nil { lastAnswer = Date() }
        if let loud = loudSince, Date().timeIntervalSince(max(loud, lastAnswer)) > configuration.stallTimeout { fail(SpeechError.stalled, generation: generation) }
    }

    private func push(_ chunk: AudioChunk, to session: any SpeechSession) {
        let expected = anchors.last.map { $0.real + fed - $0.fed } ?? chunk.time
        if anchors.isEmpty || abs(chunk.time - expected) > 0.25 {
            if !anchors.isEmpty { // a second of silence closes the sentence before the gap
                session.feed([Int16](repeating: 0, count: Int(AudioChunk.rate)))
                fed += 1
            }
            anchors.append((fed, chunk.time))
        }
        session.feed(chunk.samples)
        fed += chunk.duration
    }

    private func real(_ time: Double) -> Double {
        guard let anchor = anchors.last(where: { $0.fed <= time + 0.001 }) ?? anchors.first else { return time }
        return anchor.real + max(0, time - anchor.fed)
    }

    private func restart() async {
        restarting = true
        generation += 1
        let mine = generation
        reader?.cancel()
        let old = session
        session = nil
        await old?.cancel()
        for (attempt, delay) in ([0] + configuration.retryDelays).enumerated() {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            if closing, attempt > 1 { break }
            do {
                let next = try await engine.makeSession(locale: configuration.locale, hints: configuration.hints)
                anchors = []; fed = 0; loudSince = nil; lastAnswer = Date()
                session = next
                failure = nil
                reader = Task { [weak self] in
                    do { for try await result in next.results { await self?.receive(result, generation: mine) } } catch { if !Task.isCancelled { await self?.fail(error, generation: mine) } }
                }
                for chunk in try spool.chunks(from: settled) { push(trim(chunk), to: next) }
                restarting = false
                output(.healthy(info.channel))
                return
            } catch {
                failure = error
                output(.trouble(info.channel, error.localizedDescription))
            }
        }
        restarting = false
    }

    /// Cuts the part of a replayed chunk that already has final text.
    private func trim(_ chunk: AudioChunk) -> AudioChunk {
        let skip = min(chunk.samples.count, max(0, Int((settled - chunk.time) * AudioChunk.rate)))
        return skip == 0 ? chunk : AudioChunk(time: chunk.time + Double(skip) / AudioChunk.rate, samples: Array(chunk.samples.dropFirst(skip)))
    }

    private func fail(_ error: any Error, generation failed: Int) {
        guard failed == generation, !restarting else { return }
        failure = error
        output(.trouble(info.channel, error.localizedDescription))
        restarting = true
        Task { await restart() }
    }

    private func receive(_ result: SpeechResult, generation source: Int) {
        guard source == generation else { return }
        lastAnswer = Date()
        loudSince = nil
        guard result.isFinal else { if !result.words.isEmpty { output(.partial(info.channel, result.text)) }; return }
        let words = result.words.map { SpokenWord($0.text, real($0.start), real($0.end)) }.filter { $0.end > settled + 0.02 }
        guard let last = words.last else { return }
        settled = max(settled, last.end)
        output(.segments(SegmentSplitter.split(words).compactMap { group in
            guard let first = group.first, let last = group.last else { return nil }
            return Segment(noteID: info.noteID, channel: info.channel, start: info.offset + first.start, end: info.offset + max(last.end, first.start), text: group.map(\.text).joined(separator: " "))
        }))
    }

    /// Waits for the last words. The spool is removed only when every sound was transcribed.
    @discardableResult
    public func finish() async -> Bool {
        closing = true
        for attempt in 0..<3 {
            while restarting { try? await Task.sleep(for: .milliseconds(20)) }
            if session == nil { await restart() }
            guard let session else { continue }
            let mine = generation
            do {
                try await session.finish()
                await reader?.value
                if mine == generation, failure == nil, !restarting { spool.remove(); output(.partial(info.channel, "")); return true }
            } catch {
                failure = error
                output(.trouble(info.channel, error.localizedDescription))
            }
            self.session = nil
            if attempt == 2 { break }
        }
        spool.close()
        return false
    }

    /// True while the last attempt to recognise has failed.
    public var hasTrouble: Bool { failure != nil }
}
