import AppKit
import MeetsmithCore

/// `--probe`: what Meetsmith sees during a call, for diagnosis. Bundle ids, on/off flags and sound levels only: no sound, words or calendar data are kept.
/// Start it with `open -n -W -a /Applications/Meetsmith.app --args --probe`, so that macOS asks about permissions for Meetsmith and not for Terminal.
@MainActor enum Probe {
    static let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Meetsmith/probe.txt")

    static func run(seconds: Int = 60) async -> Bool {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let out = try? FileHandle(forWritingTo: file)
        func say(_ line: String) { print(line); out?.write(Data((line + "\n").utf8)) }

        say("Meetsmith probe \(Date().formatted(date: .numeric, time: .standard))")
        say("bundle: \(Bundle.main.bundleIdentifier ?? "-")  version: \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-")")
        say("microphone permission: \(MicCapture.permission)")
        say("system audio permission: \(SystemTapCapture.permission.map { "\($0)" } ?? "unknown")")
        say("mic level test: \(await level(of: MicCapture(echoCancellation: false), seconds: 3))")
        say("mic level test with echo cancellation: \(await level(of: MicCapture(echoCancellation: true), seconds: 3))")
        say("system audio level test (play something now): \(await level(of: SystemTapCapture(), seconds: 3))")

        let microphones = SystemAudioProcesses(), cameras = SystemCameras()
        var coordinator = MeetingCoordinator(), last = ""
        say("watching for \(seconds) seconds. Open the meeting now.")
        for second in 0..<seconds {
            var sample = MeetingSample(now: Date())
            sample.micBundleIDs = microphones.activeInputBundleIDs()
            sample.cameraOn = cameras.isCameraInUse()
            sample.frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            _ = coordinator.tick(sample)
            let apps = coordinator.listeningApps.map(\.name).joined(separator: ",")
            let line = "mic users=[\(sample.micBundleIDs.sorted().joined(separator: ", "))] meeting apps=[\(apps)] camera=\(sample.cameraOn ? "on" : "off") front=\(sample.frontmostBundleID ?? "-") prompt=\(name(coordinator.prompt))"
            if line != last || second % 10 == 0 { say(String(format: "%3d  ", second) + line); last = line }
            try? await Task.sleep(for: .seconds(1))
        }
        say("done. Saved to \(file.path)")
        try? out?.close()
        return true
    }

    private static func name(_ prompt: MeetingPrompt?) -> String {
        switch prompt {
        case .calendar: "calendar"
        case .mic(let app, _): "mic(\(app.name))"
        case .camera(let app, _): "camera(\(app?.name ?? "-"))"
        case .countdown(let app, _, _): "countdown(\(app.name))"
        case nil: "none"
        }
    }

    /// Opens the source for a few seconds and reports the loudest sample. All zeros means macOS delivers silence instead of sound.
    private static func level(of source: any ChannelCapture, seconds: Double) async -> String {
        let meter = Meter()
        do { try await source.open(deliver: { meter.add($0) }, interrupted: {}) } catch { return "failed: \(error.localizedDescription)" }
        try? await Task.sleep(for: .seconds(seconds))
        await source.close()
        let (count, peak) = meter.read()
        if count == 0 { return "no sound arrived at all" }
        return peak == 0 ? "\(count) samples, ALL ZERO (blocked by macOS)" : "\(count) samples, peak \(peak) (working)"
    }
}

private final class Meter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0, peak = 0
    func add(_ samples: [Int16]) { lock.withLock { count += samples.count; peak = max(peak, samples.map { abs(Int($0)) }.max() ?? 0) } }
    func read() -> (Int, Int) { lock.withLock { (count, peak) } }
}
