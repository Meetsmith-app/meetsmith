import CoreMediaIO
import Foundation

/// Says whether any app is using a camera right now. No picture is read.
public protocol CameraUseSource: Sendable { func isCameraInUse() -> Bool }

/// For snapshots, the self test and other runs without a real Mac camera.
public struct NoCameraUse: CameraUseSource {
    public init() {}
    public func isCameraInUse() -> Bool { false }
}

/// Reads the "running somewhere" flag of every camera through CoreMediaIO, the same light the green dot uses.
/// It needs no permission, because it never opens a camera.
public struct SystemCameras: CameraUseSource {
    public init() {}

    public func isCameraInUse() -> Bool { Self.devices().contains { Self.isRunning($0) } }

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    static func devices() -> [CMIOObjectID] {
        var where_ = address(Int(kCMIOHardwarePropertyDevices)), size: UInt32 = 0, used: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &where_, 0, nil, &size) == 0, size > 0 else { return [] }
        var list = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        let status = list.withUnsafeMutableBytes { CMIOObjectGetPropertyData(system, &where_, 0, nil, size, &used, $0.baseAddress) }
        guard status == 0 else { return [] }
        return Array(list.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    static func isRunning(_ device: CMIOObjectID) -> Bool {
        var where_ = address(Int(kCMIODevicePropertyDeviceIsRunningSomewhere)), value: UInt32 = 0, used: UInt32 = 0
        let status = withUnsafeMutablePointer(to: &value) { CMIOObjectGetPropertyData(device, &where_, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, $0) }
        return status == 0 && value != 0
    }
}
