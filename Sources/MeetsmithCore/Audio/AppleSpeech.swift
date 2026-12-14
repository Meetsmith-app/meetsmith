import AVFoundation
import Foundation
import Speech

/// On-device recognition. Dictation models cover Hebrew; the general transcriber is used for the languages it supports.
public struct AppleSpeechEngine: SpeechEngine {
    public init() {}

    private enum Module {
        case dictation(DictationTranscriber), general(SpeechTranscriber)
        var module: any SpeechModule { switch self { case .dictation(let item): item; case .general(let item): item } }
    }

    private static func module(locale id: String) async throws -> Module {
        let locale = Locale(identifier: id)
        // `supportedLocale(equivalentTo:)` also answers for languages that are not on the list, Hebrew among them.
        if let exact = await SpeechTranscriber.supportedLocales.first(where: { same($0, locale) }) {
            return .general(SpeechTranscriber(locale: exact, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange]))
        }
        guard let exact = await DictationTranscriber.supportedLocale(equivalentTo: locale) else { throw SpeechError.localeUnavailable(id) }
        return .dictation(DictationTranscriber(locale: exact, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange]))
    }

    private static func same(_ a: Locale, _ b: Locale) -> Bool { a.identifier(.bcp47) == b.identifier(.bcp47) }

    public static func isInstalled(locale: String) async -> Bool {
        guard let module = try? await module(locale: locale) else { return false }
        return await isReady(module, locale: locale)
    }
    /// The status stays "supported" for a model that another app brought and that works here, so the list of installed models counts too.
    private static func isReady(_ module: Module, locale id: String) async -> Bool {
        if await AssetInventory.status(forModules: [module.module]) == .installed { return true }
        let installed = switch module { case .dictation: await DictationTranscriber.installedLocales; case .general: await SpeechTranscriber.installedLocales }
        return installed.contains { same($0, Locale(identifier: id)) }
    }

    /// Asks macOS to download the model of a language. Called only from a button.
    public static func install(locale: String) async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [try await module(locale: locale).module]) { try await request.downloadAndInstall() }
    }

    public func makeSession(locale: String, hints: [String]) async throws -> any SpeechSession {
        let module = try await Self.module(locale: locale)
        guard await Self.isReady(module, locale: locale) else { throw SpeechError.noModel }
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: AudioChunk.rate, channels: 1, interleaved: true) else { throw SpeechError.failed(tr("Format", "פורמט")) }
        let context = AnalysisContext()
        context.contextualStrings[.general] = Array(hints.prefix(100))
        let analyzer = SpeechAnalyzer(modules: [module.module])
        try await analyzer.setContext(context)
        let results: AsyncThrowingStream<SpeechResult, any Error> = switch module {
        case .dictation(let item): Self.stream { send in for try await result in item.results { send(result.text, result.range.start.seconds, result.range.end.seconds, result.isFinal) } }
        case .general(let item): Self.stream { send in for try await result in item.results { send(result.text, result.range.start.seconds, result.range.end.seconds, result.isFinal) } }
        }
        let (input, feed) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: input)
        return AppleSpeechSession(analyzer: analyzer, feed: feed, format: format, results: results)
    }

    private static func stream(_ body: @escaping @Sendable (@escaping @Sendable (AttributedString, Double, Double, Bool) -> Void) async throws -> Void) -> AsyncThrowingStream<SpeechResult, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await body { text, start, end, isFinal in continuation.yield(SpeechResult(words: words(text, start: start, end: end), isFinal: isFinal)) }
                    continuation.finish()
                } catch { continuation.finish(throwing: SpeechError.failed(error.localizedDescription)) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Runs with a time range become words; text without one shares the range of the whole result.
    static func words(_ text: AttributedString, start: Double, end: Double) -> [SpokenWord] {
        var words: [SpokenWord] = [], joinsPrevious = false
        for run in text.runs {
            let piece = String(text[run.range].characters.filter { !"\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{2066}\u{2067}\u{2069}".contains($0) })
            let range = run.audioTimeRange
            let from = range.map(\.start.seconds) ?? words.last?.end ?? start, to = range.map(\.end.seconds) ?? words.last?.end ?? end
            let parts = piece.split(whereSeparator: \.isWhitespace).map(String.init)
            for (index, part) in parts.enumerated() {
                let continues = index == 0 && joinsPrevious && piece.first?.isWhitespace == false
                if continues, let last = words.indices.last { words[last].text += part; words[last].end = max(words[last].end, to) } else {
                    let step = (to - from) / Double(parts.count)
                    words.append(SpokenWord(part, from + step * Double(index), from + step * Double(index + 1)))
                }
            }
            joinsPrevious = piece.last?.isWhitespace == false
        }
        return words
    }
}

final class AppleSpeechSession: SpeechSession {
    let results: AsyncThrowingStream<SpeechResult, any Error>
    private let analyzer: SpeechAnalyzer
    private let feedInput: AsyncStream<AnalyzerInput>.Continuation
    private let format: AVAudioFormat

    init(analyzer: SpeechAnalyzer, feed: AsyncStream<AnalyzerInput>.Continuation, format: AVAudioFormat, results: AsyncThrowingStream<SpeechResult, any Error>) {
        self.analyzer = analyzer; feedInput = feed; self.format = format; self.results = results
    }

    func feed(_ samples: [Int16]) {
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)), let target = buffer.int16ChannelData else { return }
        samples.withUnsafeBufferPointer { source in if let base = source.baseAddress { target[0].update(from: base, count: samples.count) } }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        feedInput.yield(AnalyzerInput(buffer: buffer))
    }

    func finish() async throws {
        feedInput.finish()
        do { try await analyzer.finalizeAndFinishThroughEndOfInput() } catch { throw SpeechError.failed(error.localizedDescription) }
    }

    func cancel() async { feedInput.finish(); await analyzer.cancelAndFinishNow() }
}
