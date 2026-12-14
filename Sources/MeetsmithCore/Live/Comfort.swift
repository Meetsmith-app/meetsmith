import AppKit
import ApplicationServices
import Foundation

/// Pauses Music or Spotify when they are really playing. macOS asks once for permission to control each of them.
public enum MusicPauser {
    static let players = ["com.apple.Music", "com.spotify.client"]
    public static func pauseIfPlaying(processes: SystemAudioProcesses = SystemAudioProcesses()) {
        let playing = processes.activeOutputBundleIDs()
        for id in players where playing.contains(where: { $0 == id || $0.hasPrefix(id + ".") }) {
            DispatchQueue.global(qos: .utility).async { NSAppleScript(source: "tell application id \"\(id)\" to pause")?.executeAndReturnError(nil) }
        }
    }
}

public enum WindowArranger {
    /// Gives the meeting window the space that Meetsmith's docked window leaves free.
    @MainActor public static func place(bundleID: String, in area: CGRect, screenHeight: CGFloat) {
        guard AXIsProcessTrusted(), let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let value = AXWindowReader.copy(root, kAXFocusedWindowAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return }
        let window = value as! AXUIElement // type checked on the line above
        if (AXWindowReader.copy(window, "AXFullScreen") as? Bool) == true { return }
        // Accessibility counts from the top of the main screen.
        var origin = CGPoint(x: area.minX, y: screenHeight - area.maxY), size = area.size
        if let position = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position) }
        if let extent = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent) }
    }
}
