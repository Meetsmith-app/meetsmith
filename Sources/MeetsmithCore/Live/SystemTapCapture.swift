import AVFoundation
import CoreAudio
import Foundation

/// Everything the Mac plays except Meetsmith itself, through a private Core Audio process tap. Nothing joins the call.
public final class SystemTapCapture: ChannelCapture, @unchecked Sendable {
    public let channel = Channel.others
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "app.meetsmith.systemtap", qos: .userInitiated)
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var procedure: AudioDeviceIOProcID?
    private var listener: AudioObjectPropertyListenerBlock?

    public init() {}

    /// macOS has no public way to read this permission, and without it the tap only delivers silence. This asks the system for the status and never prompts.
    public static var permission: CalendarAccess? {
        typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
        guard let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY), let symbol = dlsym(library, "TCCAccessPreflight") else { return nil }
        switch unsafeBitCast(symbol, to: Preflight.self)("kTCCServiceAudioCapture" as CFString, nil) { case 0: return .granted; case 1: return .denied; default: return .notAsked }
    }

    /// Opens the tap for a moment, which makes macOS show its own question. Nothing is kept.
    public static func askForPermission() async {
        let probe = SystemTapCapture()
        try? await probe.open(deliver: { _ in }, interrupted: {})
        for _ in 0..<60 where permission == .notAsked { try? await Task.sleep(for: .seconds(1)) }
        await probe.close()
    }

    public func open(deliver: @escaping @Sendable ([Int16]) -> Void, interrupted: @escaping @Sendable () -> Void) async throws {
        try begin(deliver: deliver, interrupted: interrupted)
    }

    private func begin(deliver: @escaping @Sendable ([Int16]) -> Void, interrupted: @escaping @Sendable () -> Void) throws {
        try lock.withLock {
            shut()
            do {
                let description = CATapDescription(monoGlobalTapButExcludeProcesses: CoreAudioTools.ownProcess().map { [$0] } ?? [])
                description.name = "Meetsmith"
                description.isPrivate = true
                description.muteBehavior = .unmuted
                try check(AudioHardwareCreateProcessTap(description, &tap), tr("creating the system audio tap", "יצירת החיבור לשמע המערכת"))

                guard var format = CoreAudioTools.read(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription()), let source = AVAudioFormat(streamDescription: &format), let resampler = Resampler(from: source) else {
                    throw CaptureError.system(tr("The system audio format isn't supported", "פורמט שמע המערכת לא נתמך"))
                }
                let aggregate: [String: Any] = [
                    kAudioAggregateDeviceNameKey: "Meetsmith System Audio", kAudioAggregateDeviceUIDKey: "app.meetsmith.tap.\(UUID().uuidString)",
                    kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceTapAutoStartKey: true,
                    kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true] as [String: Any]],
                ]
                try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device), tr("creating the audio device", "יצירת התקן השמע"))
                let box = ResamplerBox(resampler), inputFormat = FormatBox(source)
                try check(AudioDeviceCreateIOProcIDWithBlock(&procedure, device, queue) { @Sendable _, input, _, _, _ in
                    guard let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat.format, bufferListNoCopy: input, deallocator: nil) else { return }
                    let samples = box.resampler.convert(buffer)
                    if !samples.isEmpty { deliver(samples) }
                }, tr("reading system audio", "קריאת שמע המערכת"))
                try check(AudioDeviceStart(device, procedure), tr("starting system audio", "הפעלת שמע המערכת"))

                let changed: AudioObjectPropertyListenerBlock = { @Sendable _, _ in interrupted() }
                var where_ = CoreAudioTools.address(kAudioHardwarePropertyDefaultOutputDevice)
                if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &where_, queue, changed) == noErr { listener = changed }
            } catch { shut(); throw error }
        }
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        guard status != noErr else { return }
        // 'nope' is what Core Audio returns when the recording permission is missing.
        if status == 0x6E6F_7065 { throw CaptureError.permissionDenied(.others) }
        throw CaptureError.system(tr("\(step) failed (\(status))", "\(step) נכשלה (\(status))"))
    }

    private func shut() {
        if let listener {
            var where_ = CoreAudioTools.address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &where_, queue, listener)
        }
        listener = nil
        if let procedure { AudioDeviceStop(device, procedure); AudioDeviceDestroyIOProcID(device, procedure) }
        procedure = nil
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        device = AudioObjectID(kAudioObjectUnknown); tap = AudioObjectID(kAudioObjectUnknown)
    }

    public func close() async { lock.withLock { shut() } }
}

private final class FormatBox: @unchecked Sendable { let format: AVAudioFormat; init(_ format: AVAudioFormat) { self.format = format } }
