import Foundation

public struct Automation: Codable, Sendable, Hashable, Identifiable {
    public enum Filter: Codable, Sendable, Hashable {
        case everyMeeting, guest(String), company(String), titleContains(String), series(String)
        public func matches(_ note: Note) -> Bool {
            let guests = note.event?.others ?? []
            return switch self {
            case .everyMeeting: true
            case .guest(let email): !email.isEmpty && guests.contains { $0.email == email.lowercased() }
            case .company(let domain): !domain.isEmpty && guests.contains { $0.domain == domain.lowercased() }
            case .titleContains(let text): !text.isEmpty && HebrewText.normalize(note.title).contains(HebrewText.normalize(text))
            case .series(let id): note.event?.seriesID == id
            }
        }
    }
    public enum Action: Codable, Sendable, Hashable { case addToFolder(String), webhook(String), saveMarkdown(String) }
    public var id: String
    public var name: String
    public var enabled: Bool
    /// A locked rule cannot be edited or deleted until it is unlocked.
    public var locked: Bool
    public var filter: Filter
    public var action: Action
    public init(id: String = UUID().uuidString, name: String, enabled: Bool = true, locked: Bool = false, filter: Filter, action: Action) {
        self.id = id; self.name = name; self.enabled = enabled; self.locked = locked; self.filter = filter; self.action = action
    }
}

public struct AutomationRun: Sendable, Hashable { public var automationID: String; public var noteID: String; public var error: String?; public var at: Date }

extension Store {
    public func automations() throws -> [Automation] { try db.query("SELECT json FROM automation", []) { try Self.decode(Automation.self, $0.string(0)) }.sorted { $0.name < $1.name } }
    public func save(_ rule: Automation) throws {
        if let old = try automations().first(where: { $0.id == rule.id }), old.locked, rule.locked { throw DatabaseError(code: 1, message: tr("The rule is locked. Unlock it to edit it", "הכלל נעול. בטל את הנעילה כדי לערוך אותו")) }
        try db.run("INSERT OR REPLACE INTO automation VALUES(?,?)", rule.id, try Self.encode(rule))
    }
    /// Notes the rule already filed stay where they are.
    public func deleteAutomation(_ id: String) throws {
        if try automations().first(where: { $0.id == id })?.locked == true { throw DatabaseError(code: 1, message: tr("The rule is locked. Unlock it to delete it", "הכלל נעול. בטל את הנעילה כדי למחוק אותו")) }
        try db.run("DELETE FROM automation WHERE id=?", id)
        try db.run("DELETE FROM automation_run WHERE automation_id=?", id)
    }
    public func runs(noteID: String? = nil) throws -> [AutomationRun] {
        let map: (Row) -> AutomationRun = { AutomationRun(automationID: $0.string(0), noteID: $0.string(1), error: $0.optString(2), at: $0.date(3)) }
        if let noteID { return try db.query("SELECT automation_id,note_id,error,at FROM automation_run WHERE note_id=?", noteID, map: map) }
        return try db.query("SELECT automation_id,note_id,error,at FROM automation_run ORDER BY at DESC LIMIT 100", [], map: map)
    }
    /// True when this call is the first for the pair, so a rule fires once per meeting.
    func claimRun(_ rule: String, note: String, now: Date) throws -> Bool {
        try db.transaction {
            guard try db.query("SELECT 1 FROM automation_run WHERE automation_id=? AND note_id=?", rule, note, map: { _ in 1 }).isEmpty else { return false }
            try db.run("INSERT INTO automation_run VALUES(?,?,NULL,?)", rule, note, now)
            return true
        }
    }
    func finishRun(_ rule: String, note: String, error: String?) throws { try db.run("UPDATE automation_run SET error=? WHERE automation_id=? AND note_id=?", error, rule, note) }
    public func clearRun(_ rule: String, note: String) throws { try db.run("DELETE FROM automation_run WHERE automation_id=? AND note_id=?", rule, note) }
}

public protocol WebhookSender: Sendable { func send(_ body: Data, to url: URL) async throws }

public struct WebhookError: Error, LocalizedError { public let reason: String; public var errorDescription: String? { reason } }

public struct HTTPWebhook: WebhookSender {
    public init() {}
    /// HTTPS anywhere, or plain HTTP only to this Mac.
    public static func validate(_ text: String) throws -> URL {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)), let host = url.host, !host.isEmpty else { throw WebhookError(reason: tr("The webhook address isn't valid", "כתובת ה-webhook אינה תקינה")) }
        guard url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost"].contains(host)) else { throw WebhookError(reason: tr("A webhook address must start with https", "כתובת webhook חייבת להתחיל ב-https")) }
        return url
    }
    public func send(_ body: Data, to url: URL) async throws {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let status: Int
        do { status = (try await URLSession.shared.data(for: request).1 as? HTTPURLResponse)?.statusCode ?? 0 } catch { throw WebhookError(reason: tr("Sending failed: \(error.localizedDescription)", "השליחה נכשלה: \(error.localizedDescription)")) }
        guard (200..<300).contains(status) else { throw WebhookError(reason: tr("The server returned error \(status)", "השרת החזיר שגיאה \(status)")) }
    }
}

public struct AutomationRunner: Sendable {
    private let store: Store
    private let webhook: any WebhookSender
    public init(store: Store, webhook: any WebhookSender = HTTPWebhook()) { self.store = store; self.webhook = webhook }

    /// Runs after a summary is ready, or after a meeting that will not get one. Never throws: a failure is recorded and shown.
    public func run(noteID: String, now: Date) async -> [AutomationRun] {
        guard let note = try? store.note(noteID), let rules = try? store.automations() else { return [] }
        for rule in rules where rule.enabled && rule.filter.matches(note) {
            guard (try? store.claimRun(rule.id, note: noteID, now: now)) == true else { continue }
            do { try await perform(rule.action, note: note); try store.finishRun(rule.id, note: noteID, error: nil) } catch { try? store.finishRun(rule.id, note: noteID, error: error.localizedDescription) }
        }
        return (try? store.runs(noteID: noteID)) ?? []
    }

    private func perform(_ action: Automation.Action, note: Note) async throws {
        switch action {
        case .addToFolder(let id):
            guard try store.folders().contains(where: { $0.id == id }) else { throw WebhookError(reason: tr("The folder was deleted", "התיקייה נמחקה")) }
            try store.addNote(note.id, toFolder: id)
        case .webhook(let address): try await webhook.send(try Self.payload(note: note, summary: store.summaries(noteID: note.id).last), to: try HTTPWebhook.validate(address))
        case .saveMarkdown(let folder): try MarkdownFolder.write(note: note, summary: store.summaries(noteID: note.id).last, to: URL(fileURLWithPath: folder, isDirectory: true))
        }
    }

    /// `text` is what Slack shows; the other fields serve Zapier and similar tools. The transcript is never included.
    public static func payload(note: Note, summary: Summary?) throws -> Data {
        let body: [String: Any] = [
            "text": Exporter.plainText(note: note, summary: summary), "title": note.displayTitle, "started": ISO8601DateFormatter().string(from: note.started),
            "sections": (summary?.sections ?? []).map { ["heading": $0.heading, "lines": $0.lines.map(\.text)] as [String: Any] },
            "actions": (summary?.actions ?? []).map { ["action": $0.action, "owner": $0.owner ?? "", "detail": $0.detail] },
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }
}

public enum MarkdownFolder {
    /// One file per note; the short id in the name keeps two meetings with the same title apart and lets an update replace its own file.
    public static func write(note: Note, summary: Summary?, to folder: URL) throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { throw WebhookError(reason: tr("The Markdown folder wasn't found: \(folder.lastPathComponent)", "תיקיית ה-Markdown לא נמצאה: \(folder.lastPathComponent)")) }
        let marker = String(note.id.filter { $0.isLetter || $0.isNumber }.prefix(8))
        for old in try FileManager.default.contentsOfDirectory(atPath: folder.path) where old.hasSuffix("(\(marker)).md") { try FileManager.default.removeItem(at: folder.appending(path: old)) }
        let name = "\(Exporter.fileDate(note.started)) \(Exporter.safeFileName(note.displayTitle)) (\(marker)).md"
        try Data(Exporter.markdown(note: note, summary: summary).utf8).write(to: folder.appending(path: name), options: .atomic)
    }
}
