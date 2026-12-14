import Foundation

public enum CaptureError: Error, LocalizedError, Sendable, Equatable {
    case permissionDenied(Channel), noDevice, system(String)
    public var errorDescription: String? {
        switch self {
        case .permissionDenied(.me): tr("No microphone permission. You can allow it in System Settings.", "אין הרשאה למיקרופון. אפשר לאשר אותה בהגדרות המערכת.")
        case .permissionDenied(.others): tr("No permission to record system audio. You can allow it in System Settings.", "אין הרשאה להקליט את שמע המערכת. אפשר לאשר אותה בהגדרות המערכת.")
        case .noDevice: tr("No microphone found", "לא נמצא מיקרופון")
        case .system(let reason): reason
        }
    }
}

/// Opens one sound source. `deliver` gets 16 kHz mono samples; `interrupted` is called when the device changes or disappears.
public protocol ChannelCapture: Sendable {
    var channel: Channel { get }
    func open(deliver: @escaping @Sendable ([Int16]) -> Void, interrupted: @escaping @Sendable () -> Void) async throws
    func close() async
}

/// Cuts samples into 100 ms chunks on the recording clock. A jump larger than half a second becomes a visible gap.
struct Chunker {
    static let size = 1600
    private var pending: [Int16] = []
    private var next: Double?

    mutating func add(_ samples: [Int16], now: Double) -> [AudioChunk] {
        let arrived = max(0, now - Double(samples.count) / AudioChunk.rate)
        if let expected = next.map({ $0 + Double(pending.count) / AudioChunk.rate }), arrived - expected <= 0.5 {} else { pending = []; next = max(arrived, next ?? 0) }
        pending += samples
        var out: [AudioChunk] = []
        while pending.count >= Self.size, let time = next {
            out.append(AudioChunk(time: time, samples: Array(pending.prefix(Self.size))))
            pending.removeFirst(Self.size)
            next = time + 0.1
        }
        return out
    }

    /// The last fraction of a chunk, when the source closes.
    mutating func flush() -> AudioChunk? {
        guard let time = next, !pending.isEmpty else { return nil }
        defer { next = time + Double(pending.count) / AudioChunk.rate; pending = [] }
        return AudioChunk(time: time, samples: pending)
    }
}

public protocol Sleeper: Sendable { func sleep(_ seconds: TimeInterval) async }
public struct RealSleeper: Sleeper { public init() {}; public func sleep(_ seconds: TimeInterval) async { try? await Task.sleep(for: .seconds(seconds)) } }

/// Keeps one source open: three quick attempts, then five more with growing waits. Sound that stops arriving reopens the source.
public actor CaptureSupervisor {
    public enum Status: Sendable, Equatable { case opening, running, recovering(Int), failed(String), closed }
    public static let quickAttempts = 3
    public static let retryDelays: [TimeInterval] = [1, 3, 8, 18, 30]
    public static let silenceLimit: TimeInterval = 30

    private let source: any ChannelCapture
    private let sleeper: any Sleeper
    private let clock: @Sendable () -> Double
    private let deliver: @Sendable (AudioChunk) -> Void
    private let report: @Sendable (Status) -> Void
    private var chunker = Chunker()
    private var lastArrival = 0.0
    private var generation = 0
    private var isOpen = false
    private var busy = false
    private var closed = false
    private var feed: AsyncStream<([Int16], Double)>.Continuation?
    private var pump: Task<Void, Never>?

    public init(source: any ChannelCapture, sleeper: any Sleeper = RealSleeper(), clock: @escaping @Sendable () -> Double,
                deliver: @escaping @Sendable (AudioChunk) -> Void, report: @escaping @Sendable (Status) -> Void) {
        self.source = source; self.sleeper = sleeper; self.clock = clock; self.deliver = deliver; self.report = report
    }

    /// Returns false when every attempt failed.
    @discardableResult
    public func run() async -> Bool {
        guard !busy, !closed else { return isOpen }
        busy = true
        defer { busy = false }
        report(.opening)
        var lastError = ""
        for (attempt, delay) in (Array(repeating: 0.2, count: Self.quickAttempts) + Self.retryDelays).enumerated() {
            if attempt > 0 { await sleeper.sleep(delay) }
            if closed { return false }
            if attempt >= Self.quickAttempts { report(.recovering(attempt - Self.quickAttempts + 1)) }
            generation += 1
            let mine = generation
            let (samples, feed) = AsyncStream<([Int16], Double)>.makeStream()
            let clock = clock
            self.feed = feed
            pump = Task { for await (piece, now) in samples { self.take(piece, now: now, generation: mine) } }
            do {
                try await source.open(deliver: { feed.yield(($0, clock())) }, interrupted: { Task { await self.interrupted(generation: mine) } })
                if closed { await release(); return false }
                isOpen = true
                lastArrival = clock()
                report(.running)
                return true
            } catch {
                feed.finish()
                lastError = error.localizedDescription
                if case CaptureError.permissionDenied = error { break } // asking again will not help
            }
        }
        isOpen = false
        report(.failed(lastError))
        return false
    }

    private func take(_ samples: [Int16], now: Double, generation source: Int) {
        guard source == generation, !closed else { return }
        lastArrival = now
        for chunk in chunker.add(samples, now: now) { deliver(chunk) }
    }

    private func interrupted(generation source: Int) async {
        guard source == generation, !closed, !busy else { return }
        await reopen()
    }

    /// Releases the device, then waits for the sound that is already on its way.
    private func release() async {
        isOpen = false
        await source.close()
        feed?.finish()
        await pump?.value
        feed = nil; pump = nil
        if let rest = chunker.flush() { deliver(rest) }
    }

    private func reopen() async {
        busy = true
        await release()
        generation += 1
        busy = false
        await run()
    }

    /// Called about once a second.
    public func checkAlive() async { if isOpen, !busy, !closed, clock() - lastArrival > Self.silenceLimit { await reopen() } }

    public func close() async {
        await release()
        closed = true
        report(.closed)
    }
}
