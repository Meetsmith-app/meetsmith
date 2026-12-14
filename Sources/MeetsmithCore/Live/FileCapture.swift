import AVFoundation
import Foundation

/// Plays a sound file into the pipeline in place of a device. Used by `--simulate` and `--selftest`.
public final class FileCapture: ChannelCapture, @unchecked Sendable {
    public let channel: Channel
    private let file: URL
    /// 1 is real time.
    private let speed: Double
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    public init(channel: Channel, file: URL, speed: Double) { self.channel = channel; self.file = file; self.speed = speed }

    public static func samples(_ file: URL) throws -> [Int16] {
        let source = try AVAudioFile(forReading: file)
        guard let resampler = Resampler(from: source.processingFormat), let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: 16_384) else { throw CaptureError.system(tr("The audio file isn't supported", "קובץ הקול לא נתמך")) }
        var all: [Int16] = []
        while source.framePosition < source.length { try source.read(into: buffer); if buffer.frameLength == 0 { break }; all += resampler.convert(buffer) }
        return all
    }

    public func open(deliver: @escaping @Sendable ([Int16]) -> Void, interrupted: @escaping @Sendable () -> Void) async throws {
        let samples = try Self.samples(file), speed = speed
        let player = Task {
            for start in stride(from: 0, to: samples.count, by: 1600) {
                if Task.isCancelled { return }
                deliver(Array(samples[start..<min(start + 1600, samples.count)]))
                try? await Task.sleep(for: .seconds(0.1 / speed))
            }
        }
        lock.withLock { task = player }
    }
    public func waitForEnd() async { await lock.withLock { task }?.value }
    public func close() async { let player = lock.withLock { task }; player?.cancel(); await player?.value }
}
