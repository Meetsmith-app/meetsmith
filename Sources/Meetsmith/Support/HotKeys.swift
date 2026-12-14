import AppKit
import Carbon.HIToolbox
import MeetsmithCore
import SwiftUI

/// System-wide shortcuts. They need no permission.
@MainActor final class HotKeys {
    private var registered: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?

    func register(_ keys: [(HotKey, () -> Void)]) -> Bool {
        registered.forEach { UnregisterEventHotKey($0) }
        registered = []; actions = [:]
        if handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard let context else { return noErr }
                let keys = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue(), number = id.id
                MainActor.assumeIsolated { keys.actions[number]?() } // Carbon calls on the main thread
                return noErr
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        var complete = true
        for (index, item) in keys.enumerated() {
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(item.0.keyCode, item.0.modifiers, EventHotKeyID(signature: 0x4B53_4856, id: UInt32(index + 1)), GetApplicationEventTarget(), 0, &reference)
            if status == noErr, let reference { registered.append(reference); actions[UInt32(index + 1)] = item.1 } else { complete = false }
        }
        return complete
    }
}

struct HotKeyRow: View {
    let title: String
    @Binding var key: HotKey
    @State private var monitor: Any?
    var body: some View {
        Labeled(title: title) {
            Button(monitor == nil ? key.display : tr("Press a shortcut", "הקש קיצור")) { monitor == nil ? listen() : stop() }.buttonStyle(QuietButton()).onDisappear(perform: stop).environment(\.layoutDirection, .leftToRight)
        }
    }
    private func listen() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 53 { stop(); return nil }
            guard !flags.subtracting(.shift).isEmpty else { return nil } // a bare letter would swallow normal typing
            var mask: Int = 0, text = ""
            if flags.contains(.control) { mask |= controlKey; text += "⌃" }
            if flags.contains(.option) { mask |= optionKey; text += "⌥" }
            if flags.contains(.shift) { mask |= shiftKey; text += "⇧" }
            if flags.contains(.command) { mask |= cmdKey; text += "⌘" }
            let name = event.keyCode == 49 ? tr("Space", "רווח") : (event.charactersIgnoringModifiers ?? "").uppercased()
            key = HotKey(keyCode: UInt32(event.keyCode), modifiers: UInt32(mask), display: "\(text) \(name)")
            stop()
            return nil
        }
    }
    private func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
}
