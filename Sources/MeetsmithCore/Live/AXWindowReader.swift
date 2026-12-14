import AppKit
import ApplicationServices
import Foundation

/// Reads window titles, page addresses and control names of a meeting app. Takes no picture of the screen.
public final class AXWindowReader: WindowReader, @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.meetsmith.ax", qos: .utility)
    public init() {}
    public var isTrusted: Bool { AXIsProcessTrusted() }

    /// Opens the system dialog. Called only from a button that explains why.
    @MainActor public static func askForPermission() { AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }

    public func windows(bundleID: String) async -> [WindowSnapshot] {
        guard isTrusted else { return [] }
        return await withCheckedContinuation { done in queue.async { done.resume(returning: Self.read(bundleID)) } }
    }

    private static func read(_ bundleID: String) -> [WindowSnapshot] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).flatMap { app -> [WindowSnapshot] in
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 1)
            let windows = copy(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
            return windows.prefix(8).map { window in
                var walk = Walk(deadline: Date().addingTimeInterval(3))
                walk.visit(window, depth: 0)
                return WindowSnapshot(title: copy(window, kAXTitleAttribute) as? String ?? "", url: walk.url ?? "", labels: walk.labels)
            }
        }
    }

    private struct Walk {
        let deadline: Date
        var labels: [String] = []
        var url: String?
        var count = 0
        init(deadline: Date) { self.deadline = deadline }

        mutating func visit(_ element: AXUIElement, depth: Int) {
            guard depth < 45, count < 4000, Date() < deadline else { return }
            count += 1
            let role = copy(element, kAXRoleAttribute) as? String
            // Text the user types is never read, only names of controls and shown text.
            if role != kAXTextAreaRole, role != kAXTextFieldRole {
                for name in [kAXTitleAttribute, kAXDescriptionAttribute] { if let text = copy(element, name) as? String, !text.isEmpty { labels.append(String(text.prefix(300))) } }
                if role == kAXStaticTextRole, let text = copy(element, kAXValueAttribute) as? String, !text.isEmpty { labels.append(String(text.prefix(300))) }
            }
            if role == "AXWebArea", url == nil { url = (copy(element, kAXURLAttribute) as? URL)?.absoluteString }
            for child in copy(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child, depth: depth + 1) }
        }
    }

    static func copy(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
