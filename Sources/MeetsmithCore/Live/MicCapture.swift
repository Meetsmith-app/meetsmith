import AVFoundation
import Foundation

public final class MicCapture: ChannelCapture, @unchecked Sendable {
    public let channel = Channel.me
    private let lock = NSLock()
    /// Voice processing can deliver nothing but zeros, for example while a meeting app uses it on the same microphone.
    /// It is then switched off for the rest of this recording, and the plain microphone is used.
    private var echoCancellation: Bool
    private var engine: AVAudioEngine?
    private var observer: (any NSObjectProtocol)?

    public init(echoCancellation: Bool) { self.echoCancellation = echoCancellation }

    public static var permission: CalendarAccess {
        switch AVCaptureDevice.authorizationStatus(for: .audio) { case .authorized: .granted; case .notDetermined: .notAsked; default: .denied }
    }

    public func open(deliver: @escaping @Sendable ([Int16]) -> Void, interrupted: @escaping @Sendable () -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw CaptureError.permissionDenied(.me) }
        try begin(deliver: deliver, interrupted: interrupted)
    }

    private func begin(deliver: @escaping @Sendable ([Int16]) -> Void, interrupted: @escaping @Sendable () -> Void) throws {
        try lock.withLock {
            shut()
            let engine = AVAudioEngine(), input = engine.inputNode
            if echoCancellation {
                try input.setVoiceProcessingEnabled(true)
                input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0, let resampler = Resampler(from: format) else { throw CaptureError.noDevice }
            let box = ResamplerBox(resampler), zeros = ZeroCounter(), processing = echoCancellation
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { @Sendable [weak self] buffer, _ in
                let samples = box.resampler.convert(buffer)
                guard !samples.isEmpty else { return }
                deliver(samples)
                if processing, zeros.silentTooLong(samples) {
                    DispatchQueue.global(qos: .userInitiated).async { self?.dropVoiceProcessing(deliver: deliver, interrupted: interrupted) }
                }
            }
            // Fires when headphones connect or disconnect and after sleep.
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { @Sendable _ in interrupted() }
            engine.prepare()
            do { try engine.start() } catch { input.removeTap(onBus: 0); shut(); throw CaptureError.system(error.localizedDescription) }
            self.engine = engine
        }
    }

    private func dropVoiceProcessing(deliver: @escaping @Sendable ([Int16]) -> Void, interrupted: @escaping @Sendable () -> Void) {
        let wasOn = lock.withLock { () -> Bool in
            guard echoCancellation, engine != nil else { return false }
            echoCancellation = false
            return true
        }
        guard wasOn else { return }
        do { try begin(deliver: deliver, interrupted: interrupted) } catch { interrupted() }
    }

    private func shut() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let engine { engine.inputNode.removeTap(onBus: 0); engine.stop() }
        engine = nil
    }

    public func close() async { lock.withLock { shut() } }
}

/// Counts exact zeros from the one audio thread of a tap: three seconds of them mean the input is blocked, not quiet.
final class ZeroCounter: @unchecked Sendable {
    private var count = 0, fired = false
    func silentTooLong(_ samples: [Int16]) -> Bool {
        guard !fired else { return false }
        if samples.contains(where: { $0 != 0 }) { count = 0; return false }
        count += samples.count
        if count >= Int(AudioChunk.rate) * 3 { fired = true; return true }
        return false
    }
}

/// Touched only from the one audio thread of its tap.
final class ResamplerBox: @unchecked Sendable { let resampler: Resampler; init(_ resampler: Resampler) { self.resampler = resampler } }
