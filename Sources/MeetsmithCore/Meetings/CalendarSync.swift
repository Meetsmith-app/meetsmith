import Foundation

public enum CalendarAccess: Sendable, Equatable { case notAsked, granted, denied }

public struct CalendarInfo: Sendable, Hashable, Identifiable {
    public var id: String, name: String, account: String
    public init(id: String, name: String, account: String) { self.id = id; self.name = name; self.account = account }
}

public protocol CalendarSource: Sendable {
    func access() async -> CalendarAccess
    func requestAccess() async -> CalendarAccess
    func calendars() async -> [CalendarInfo]
    /// `refresh` asks the system to contact the remote accounts first.
    func events(from: Date, to: Date, refresh: Bool) async throws -> [CalendarEvent]
}

public enum CalendarSyncState: Sendable, Equatable { case disconnected, syncing, upToDate(Date), stale(Date?, String) }

public actor CalendarSync {
    public static let checkInterval: TimeInterval = 10 * 60
    public static let refreshInterval: TimeInterval = 30 * 60
    public static let fullInterval: TimeInterval = 60 * 60

    public private(set) var state = CalendarSyncState.disconnected
    private let source: any CalendarSource
    private let store: Store
    private var lastSuccess: Date?
    private var lastRefresh: Date?
    private var lastFull: Date?

    public init(source: any CalendarSource, store: Store) { self.source = source; self.store = store }

    /// Called every few minutes and after each change notification. Near events are read every time, the wide range hourly.
    @discardableResult
    public func sync(now: Date, excluded: Set<String> = [], force: Bool = false) async -> CalendarSyncState {
        guard await source.access() == .granted else { state = .disconnected; return state }
        state = .syncing
        let full = force || lastFull.map { now.timeIntervalSince($0) >= Self.fullInterval } ?? true
        let refresh = force || lastRefresh.map { now.timeIntervalSince($0) >= Self.refreshInterval } ?? true
        let from = now.addingTimeInterval(full ? -30 * 86400 : -86400), to = now.addingTimeInterval(full ? 30 * 86400 : 3 * 86400)
        do {
            let events = try await source.events(from: from, to: to, refresh: refresh).filter { !excluded.contains($0.calendarID) }
            try store.replaceEvents(events, from: from, to: to)
            lastSuccess = now
            if full { lastFull = now }
            if refresh { lastRefresh = now }
            state = .upToDate(now)
        } catch {
            state = .stale(lastSuccess, error.localizedDescription)
        }
        return state
    }

    public func disconnectIfNeeded() async { if await source.access() != .granted { state = .disconnected } }
}

extension Store {
    /// The source is the truth for the whole range: moved events change, missing ones disappear.
    public func replaceEvents(_ events: [CalendarEvent], from: Date, to: Date) throws {
        try db.transaction {
            try db.run("DELETE FROM event WHERE start<? AND end>?", to, from)
            for event in events {
                try db.run("INSERT OR REPLACE INTO event VALUES(?,?,?,?,?)", event.id, event.calendarID, event.start, event.end, try Self.encode(event))
            }
        }
    }
    public func events(from: Date, to: Date) throws -> [CalendarEvent] {
        try db.query("SELECT json FROM event WHERE start<? AND end>? ORDER BY start", to, from) { try Self.decode(CalendarEvent.self, $0.string(0)) }
    }
    public func event(_ id: String) throws -> CalendarEvent? {
        try db.query("SELECT json FROM event WHERE id=?", id) { try Self.decode(CalendarEvent.self, $0.string(0)) }.first
    }
}
