import AVFoundation
import Foundation

/// Any device format to 16 kHz mono Int16, keeping filter state between buffers.
public final class Resampler {
    private let converter: AVAudioConverter
    private let output: AVAudioFormat
    private let ratio: Double

    public init?(from input: AVAudioFormat) {
        guard input.sampleRate > 0, let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: AudioChunk.rate, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: input, to: output) else { return nil }
        converter.downmix = input.channelCount > 1
        converter.primeMethod = .none
        self.converter = converter; self.output = output
        ratio = AudioChunk.rate / input.sampleRate
    }

    public func convert(_ buffer: AVAudioPCMBuffer) -> [Int16] {
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard buffer.frameLength > 0, let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return [] }
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = buffer // the block runs synchronously inside convert
        var error: NSError?
        converter.convert(to: result, error: &error) { _, status in
            guard let next = pending else { status.pointee = .noDataNow; return nil }
            pending = nil
            status.pointee = .haveData
            return next
        }
        guard error == nil, let samples = result.int16ChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: samples[0], count: Int(result.frameLength)))
    }
}
