import Foundation
import MeetsmithCore

/// A short local log for diagnosing detection and recording: bundle ids, states, permissions and sound levels.
/// Never words, sound, titles, names or calendar data. Kept in ~/Library/Logs/Meetsmith/meetsmith.log, at most about 2 MB.
final class DiagnosticLog: @unchecked Sendable {
    static let shared = DiagnosticLog()
    static let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/Meetsmith/meetsmith.log")

    private let lock = NSLock()
    private var last: [String: String] = [:]
    private var peaks: [Channel: (since: Date, peak: Double, count: Int)] = [:]
    private let clock: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"; return f }()

    /// Writes one line.
    func write(_ text: String) {
        lock.withLock {
            let folder = Self.file.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let size = (try? FileManager.default.attributesOfItem(atPath: Self.file.path))?[.size] as? Int, size > 2_000_000 {
                let old = folder.appending(path: "meetsmith.old.log")
                try? FileManager.default.removeItem(at: old)
                try? FileManager.default.moveItem(at: Self.file, to: old)
            }
            let line = Data("\(clock.string(from: Date()))  \(text)\n".utf8)
            if let handle = try? FileHandle(forWritingTo: Self.file) {
                handle.seekToEndOfFile(); handle.write(line); try? handle.close()
            } else {
                FileManager.default.createFile(atPath: Self.file.path, contents: line)
            }
        }
    }

    /// Writes the line only when it differs from the last one under the same key.
    func change(_ key: String, _ text: String) {
        let fresh = lock.withLock { () -> Bool in
            guard last[key] != text else { return false }
            last[key] = text
            return true
        }
        if fresh { write(text) }
    }

    /// Sound levels, summed up every five seconds for each channel.
    func level(_ channel: Channel, _ level: Double) {
        let now = Date()
        let report = lock.withLock { () -> String? in
            var entry = peaks[channel] ?? (since: now, peak: 0, count: 0)
            entry.peak = max(entry.peak, level); entry.count += 1
            if now.timeIntervalSince(entry.since) >= 5 {
                peaks[channel] = (since: now, peak: 0, count: 0)
                return "level \(channel.rawValue): peak \(String(format: "%.4f", entry.peak)) over \(entry.count) readings"
            }
            peaks[channel] = entry
            return nil
        }
        if let report { write(report) }
    }
}
