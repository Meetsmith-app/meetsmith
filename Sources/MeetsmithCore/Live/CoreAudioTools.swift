import CoreAudio
import Foundation

enum CoreAudioTools {
    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    static func read<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var where_ = address(selector), size = UInt32(MemoryLayout<T>.size), value = initial
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &where_, 0, nil, &size, $0) }
        return status == noErr ? value : nil
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var where_ = address(selector), size = UInt32(MemoryLayout<CFString?>.size), value: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &where_, 0, nil, &size, $0) }
        return status == noErr ? value?.takeRetainedValue() as String? : nil
    }

    static func processes() -> [AudioObjectID] {
        var where_ = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &where_, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &where_, 0, nil, &size, &list) == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func bundleIDs(running selector: AudioObjectPropertySelector) -> Set<String> {
        Set(processes().filter { read($0, selector, UInt32(0)) == 1 }.compactMap { string($0, kAudioProcessPropertyBundleID) }.filter { !$0.isEmpty })
    }

    static func ownProcess() -> AudioObjectID? {
        var where_ = address(kAudioHardwarePropertyTranslatePIDToProcessObject), pid = getpid(), object = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &where_, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }
}

/// Which processes use sound right now. Reads only names and flags, never sound, and needs no permission.
public struct SystemAudioProcesses: MicProcessSource {
    public init() {}
    public func activeInputBundleIDs() -> Set<String> { CoreAudioTools.bundleIDs(running: kAudioProcessPropertyIsRunningInput).subtracting([Bundle.main.bundleIdentifier ?? "app.meetsmith.mac"]) }
    public func activeOutputBundleIDs() -> Set<String> { CoreAudioTools.bundleIDs(running: kAudioProcessPropertyIsRunningOutput) }
}
