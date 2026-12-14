import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Small brightness fingerprint; nearby values mean the same slide.
public enum ImageFingerprint {
    public static func make(_ image: CGImage) -> [UInt8]? {
        let width = 33, height = 32
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }
    public static func distance(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        return zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
    }
}

/// Keeps a picture once it has stayed still for two looks, and only if it was not kept before.
public struct SlideKeeper: Sendable {
    static let same = 3.0
    private var previous: [UInt8]?
    private var kept: [[UInt8]] = []
    public init() {}
    public mutating func shouldKeep(_ print: [UInt8]) -> Bool {
        defer { previous = print }
        guard let previous, ImageFingerprint.distance(previous, print) < Self.same else { return false }
        guard !kept.contains(where: { ImageFingerprint.distance($0, print) < Self.same }) else { return false }
        kept.append(print)
        return true
    }
}

/// Which window may be photographed: one that belongs to the meeting app and is recognised as the meeting itself.
public enum ShotPolicy {
    public static func allowed(windowTitle: String, windowBundleID: String, meetingBundleID: String, meetingTitle: String) -> Bool {
        !windowTitle.isEmpty && windowBundleID == meetingBundleID && windowTitle == meetingTitle
    }
}

public enum MeetingWindowCamera {
    public static let interval: TimeInterval = 4
    public static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }
    /// Opens the system dialog. Called only from a button that explains why.
    public static func askForPermission() { CGRequestScreenCaptureAccess() }

    /// A picture of that one window, even when something covers it. Never the whole screen.
    public static func shot(meetingBundleID: String, meetingTitle: String) async -> CGImage? {
        guard hasPermission, let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return nil }
        guard let window = content.windows.first(where: { ShotPolicy.allowed(windowTitle: $0.title ?? "", windowBundleID: $0.owningApplication?.bundleIdentifier ?? "", meetingBundleID: meetingBundleID, meetingTitle: meetingTitle) && $0.frame.width > 300 }) else { return nil }
        let configuration = SCStreamConfiguration()
        let scale = min(2, 1600 / window.frame.width)
        configuration.width = Int(window.frame.width * scale); configuration.height = Int(window.frame.height * scale)
        configuration.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration)
    }

    public static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        return CGImageDestinationFinalize(target) ? data as Data : nil
    }
}
