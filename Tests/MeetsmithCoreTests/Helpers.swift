import CryptoKit
import Foundation
@testable import MeetsmithCore

let day: TimeInterval = 86400
let base = Date(timeIntervalSince1970: 1_797_240_000) // a fixed morning in December 2026

func freshStore() throws -> Store {
    try Store(home: FileManager.default.temporaryDirectory.appending(path: "meetsmith-test-\(UUID().uuidString)"))
}

let me = Attendee(name: "נועם", email: "noam@ours.co.il", response: .accepted, isSelf: true)
func guest(_ name: String, _ email: String) -> Attendee { Attendee(name: name, email: email) }

func event(_ id: String, _ title: String = "פגישה", at start: Date, minutes: Double = 60, guests: [Attendee] = [guest("דנה", "dana@client.com")], location: String = "", notes: String = "", series: String? = nil, allDay: Bool = false, mine: Attendee = me) -> CalendarEvent {
    CalendarEvent(id: id, title: title, start: start, end: start.addingTimeInterval(minutes * 60), isAllDay: allDay, attendees: guests.isEmpty ? [] : [mine] + guests, location: location, notes: notes, seriesID: series)
}

@discardableResult
func makeNote(_ store: Store, _ title: String, at start: Date = base, event: CalendarEvent? = nil, lines: [(Channel, String)] = [], personal: String = "") throws -> Note {
    let note = Note(title: title, titleIsAutomatic: false, started: start, ended: start.addingTimeInterval(1800), event: event, personalNote: personal)
    try store.save(note, now: start)
    try store.add(lines.enumerated().map { Segment(noteID: note.id, channel: $1.0, start: Double($0) * 10, end: Double($0) * 10 + 8, text: $1.1) })
    return note
}

func summary(_ store: Store, _ note: Note, line: String, action: String? = nil, owner: String? = nil) throws -> Summary {
    let source = try store.segments(noteID: note.id).prefix(1).map(\.id)
    let value = Summary(noteID: note.id, templateID: "builtin.general", templateName: "לפי נושאים", sections: [SummarySection(heading: "עיקר", lines: [SummaryLine(text: line, sources: source)])],
                        actions: action.map { [ActionItem(action: $0, owner: owner, sources: source)] } ?? [], created: note.started)
    try store.save(value)
    return value
}

final class FakeCalendar: CalendarSource, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [CalendarEvent]; private var allowed: CalendarAccess; private var broken = false
    init(_ items: [CalendarEvent], access: CalendarAccess = .granted) { self.items = items; allowed = access }
    func set(_ new: [CalendarEvent]) { lock.withLock { items = new } }
    func fail(_ on: Bool) { lock.withLock { broken = on } }
    func access() async -> CalendarAccess { lock.withLock { allowed } }
    func requestAccess() async -> CalendarAccess { lock.withLock { allowed } }
    func calendars() async -> [CalendarInfo] { [] }
    func events(from: Date, to: Date, refresh: Bool) async throws -> [CalendarEvent] {
        try lock.withLock { if broken { throw URLError(.notConnectedToInternet) }; return items.filter { $0.start < to && $0.end > from } }
    }
}

/// Recogniser whose "audio" encodes words: every second of samples holds one constant value, the index of a word in `script`.
final class ScriptedSpeech: SpeechEngine, @unchecked Sendable {
    private let lock = NSLock()
    private let script: [String]
    private var failAfter: [Int?]
    private var refuse: Int
    private(set) var sessions = 0
    private var silentSessions: Int
    /// `failAfter[n]` makes session n break after that many words; `refuse` makes the first calls throw.
    init(_ script: [String], failAfter: [Int?] = [], refuse: Int = 0, silentSessions: Int = 0) { self.script = script; self.failAfter = failAfter; self.refuse = refuse; self.silentSessions = silentSessions }
    var sessionCount: Int { lock.withLock { sessions } }
    func makeSession(locale: String, hints: [String]) async throws -> any SpeechSession {
        try lock.withLock {
            if refuse > 0 { refuse -= 1; throw SpeechError.failed("אין מנוע") }
            let limit = sessions < failAfter.count ? failAfter[sessions] : nil
            sessions += 1
            return ScriptedSession(script: script, failAfter: limit, silent: sessions <= silentSessions)
        }
    }
}

final class ScriptedSession: SpeechSession, @unchecked Sendable {
    let results: AsyncThrowingStream<SpeechResult, any Error>
    private let send: AsyncThrowingStream<SpeechResult, any Error>.Continuation
    private let lock = NSLock()
    private let script: [String]; private let failAfter: Int?; private let silent: Bool
    private var buffer: [Int16] = []; private var position = 0.0; private var count = 0; private var dead = false
    init(script: [String], failAfter: Int?, silent: Bool) { self.script = script; self.failAfter = failAfter; self.silent = silent; (results, send) = AsyncThrowingStream.makeStream() }
    func feed(_ samples: [Int16]) {
        lock.withLock {
            guard !silent, !dead else { return }
            buffer += samples
            while buffer.count >= 16_000 {
                let word = Array(buffer.prefix(16_000)); buffer.removeFirst(16_000)
                let index = Int(word[8000]) / 1000 - 1
                if word[8000] != 0, word[8000] == word[100], script.indices.contains(index) {
                    if let failAfter, count >= failAfter { dead = true; send.finish(throwing: SpeechError.failed("נפל")); return }
                    send.yield(SpeechResult(words: [SpokenWord(script[index], position, position + 1)], isFinal: false))
                    send.yield(SpeechResult(words: [SpokenWord(script[index], position, position + 1)], isFinal: true))
                    count += 1
                }
                position += 1
            }
        }
    }
    func finish() async throws { send.finish() }
    func cancel() async { send.finish() }
}

func wordAudio(_ index: Int) -> [Int16] { [Int16](repeating: Int16((index + 1) * 1000), count: 16_000) }

/// Plays prepared samples into the pipeline at once.
final class FakeCapture: ChannelCapture, @unchecked Sendable {
    let channel: Channel
    private let lock = NSLock()
    private var failures: Int
    private let error: CaptureError
    private(set) var opens = 0
    private var deliver: (@Sendable ([Int16]) -> Void)?
    private var interrupted: (@Sendable () -> Void)?
    init(_ channel: Channel, failures: Int = 0, error: CaptureError = .noDevice) { self.channel = channel; self.failures = failures; self.error = error }
    func open(deliver: @escaping @Sendable ([Int16]) -> Void, interrupted: @escaping @Sendable () -> Void) async throws {
        try lock.withLock { opens += 1; if failures > 0 { failures -= 1; throw error }; self.deliver = deliver; self.interrupted = interrupted }
    }
    func close() async { lock.withLock { deliver = nil } }
    func play(_ samples: [Int16]) { lock.withLock { deliver }?(samples) }
    func unplug() { lock.withLock { interrupted }?() }
    var openCount: Int { lock.withLock { opens } }
}

final class Recorder<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock(); private var stored: [T] = []
    func add(_ item: T) { lock.withLock { stored.append(item) } }
    var items: [T] { lock.withLock { stored } }
}

struct InstantSleeper: Sleeper {
    let log: Recorder<TimeInterval>
    func sleep(_ seconds: TimeInterval) async { log.add(seconds); await Task.yield() }
}

func waitUntil(_ seconds: Double = 5, _ condition: () async throws -> Bool) async rethrows -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if try await condition() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
    return try await condition()
}

let testKey = SymmetricKey(data: Data(repeating: 7, count: 32))
