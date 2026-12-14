import Foundation

/// The only things Meetsmith can ask of the user's connected accounts. There is no way to express a change here.
public enum ConnectorCall: Sendable, Equatable {
    case searchMail(query: String, limit: Int)
    case mailThread(id: String)
    case calendarEvents(from: Date, to: Date)

    static let readTools: Set<String> = ["mcp__claude_ai_Gmail__search_threads", "mcp__claude_ai_Gmail__get_thread",
                                         "mcp__claude_ai_Google_Calendar__list_events", "mcp__claude_ai_Google_Calendar__list_calendars"]
    static let mailServer = "mcp__claude_ai_Gmail", calendarServer = "mcp__claude_ai_Google_Calendar"

    var tool: String {
        switch self {
        case .searchMail: "mcp__claude_ai_Gmail__search_threads"
        case .mailThread: "mcp__claude_ai_Gmail__get_thread"
        case .calendarEvents: "mcp__claude_ai_Google_Calendar__list_events"
        }
    }
    var service: String { if case .calendarEvents = self { "Google Calendar" } else { "Gmail" } }
    var arguments: [String: any Sendable] {
        switch self {
        case .searchMail(let query, let limit): ["query": query, "pageSize": limit]
        case .mailThread(let id): ["threadId": id]
        case .calendarEvents(let from, let to): ["startTime": from.formatted(.iso8601), "endTime": to.formatted(.iso8601), "pageSize": 100]
        }
    }
}

public enum ConnectorError: Error, Sendable, Equatable, LocalizedError {
    case notConnected(String), unsafeTools, wrongCall, toolFailed(String), badData
    public var errorDescription: String? {
        switch self {
        case .notConnected(let name): tr("\(name) isn't connected to your Claude account. You can connect it at claude.ai, in Settings, under Connectors.", "\(name) לא מחובר לחשבון Claude שלך. אפשר לחבר אותו ב-claude.ai, בהגדרות, תחת Connectors.")
        case .unsafeTools: tr("Claude Code offered tools that Meetsmith doesn't allow, so the read was stopped.", "Claude Code הציע כלים ש-Meetsmith לא מרשה, ולכן הקריאה נעצרה.")
        case .wrongCall: tr("Claude asked for a different read than the one requested, so it was stopped.", "Claude ביקש קריאה אחרת מזו שהתבקשה, ולכן היא נעצרה.")
        case .toolFailed(let name): tr("Reading from \(name) failed.", "הקריאה מ-\(name) נכשלה.")
        case .badData: tr("The answer didn't arrive in the expected format.", "התשובה לא הגיעה במבנה צפוי.")
        }
    }
}

public protocol Connector: Sendable {
    /// The raw JSON that the service returned.
    func call(_ call: ConnectorCall) async throws -> Data
}

/// Reads through the connectors of the user's Claude account, with the `claude` command as the carrier.
/// One process makes one call with one permitted tool and fixed arguments. The process is killed the moment the result arrives,
/// so a model that holds a tool never goes on to act on what somebody wrote in a mail.
public actor ClaudeConnector: Connector {
    private let executable: URL
    private let timeout: TimeInterval
    /// Names of connectors and tools to switch off, learned from what the command lists before its first question.
    private var denied: Set<String>
    private let remember: @Sendable (Set<String>) -> Void

    public init(executable: URL, timeout: TimeInterval = 45, denied: Set<String> = [], remember: @escaping @Sendable (Set<String>) -> Void = { _ in }) {
        self.executable = executable; self.timeout = timeout; self.denied = denied; self.remember = remember
    }

    /// Everything in the two services that changes something, plus reads that are not needed.
    static let blockedTools: [String] = [
        "apply_sensitive_message_label", "apply_sensitive_thread_label", "create_draft", "create_label", "delete_draft", "delete_label", "forward", "get_draft", "get_message",
        "label_message", "label_thread", "list_drafts", "list_labels", "mark_message_spam", "mark_thread_spam", "reply", "send_message", "trash_message", "trash_thread",
        "unlabel_message", "unlabel_thread", "unmark_message_spam", "unmark_thread_spam", "untrash_message", "untrash_thread", "update_draft", "update_label", "update_message_labels",
    ].map { "\(ConnectorCall.mailServer)__\($0)" } + ["create_event", "delete_event", "get_event", "respond_to_event", "search_events", "suggest_time", "update_event"].map { "\(ConnectorCall.calendarServer)__\($0)" }

    static func arguments(_ call: ConnectorCall, denied: Set<String>) -> [String] {
        let otherServer = call.tool.hasPrefix(ConnectorCall.mailServer) ? ConnectorCall.calendarServer : ConnectorCall.mailServer
        let deny = Set(blockedTools).union(denied).union([otherServer]).subtracting(ConnectorCall.readTools).subtracting([otherServer == ConnectorCall.mailServer ? ConnectorCall.calendarServer : ConnectorCall.mailServer])
        return ["-p", "--model", "haiku", "--tools", "", "--allowedTools", call.tool, "--disallowedTools"] + deny.sorted() + [
            "--permission-mode", "manual", "--setting-sources", "project", "--no-session-persistence",
            "--system-prompt", "Make exactly the one tool call you are given, with exactly the given arguments. Change nothing.", "--output-format", "stream-json", "--verbose"]
    }

    static func environment() -> [String: String] {
        ClaudeCLIEngine.environment().merging(["ENABLE_TOOL_SEARCH": "false", "MCP_CONNECTION_NONBLOCKING": "false", "MAX_MCP_OUTPUT_TOKENS": "200000"]) { $1 }
    }

    static func prompt(_ call: ConnectorCall) throws -> String {
        let json = try JSONSerialization.data(withJSONObject: call.arguments, options: [.sortedKeys, .withoutEscapingSlashes])
        return "Call \(call.tool) once with these arguments:\n\(String(decoding: json, as: UTF8.self))"
    }

    /// What to switch off when the command offers more than the four read tools: a whole connector, or one tool of the two services in use.
    static func extraNames(_ tools: [String]) -> Set<String> {
        Set(tools.filter { !ConnectorCall.readTools.contains($0) }.map { name in
            let parts = name.components(separatedBy: "__")
            let server = parts.prefix(2).joined(separator: "__")
            return parts.count < 3 || server == ConnectorCall.mailServer || server == ConnectorCall.calendarServer ? name : server
        })
    }

    public func call(_ call: ConnectorCall) async throws -> Data {
        for _ in 0..<2 {
            switch try await run(call) {
            case .data(let data): return data
            case .extraTools(let names):
                let before = denied
                denied.formUnion(names)
                guard denied != before else { throw ConnectorError.unsafeTools }
                remember(denied)
            }
        }
        throw ConnectorError.unsafeTools
    }

    private enum Outcome: Sendable { case data(Data), extraTools(Set<String>) }

    private func run(_ call: ConnectorCall) async throws -> Outcome {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw LLMError.notInstalled }
        let process = Process(), input = Pipe(), output = Pipe()
        let folder = FileManager.default.temporaryDirectory.appending(path: "meetsmith-connect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        process.executableURL = executable
        process.arguments = Self.arguments(call, denied: denied)
        process.environment = Self.environment()
        process.currentDirectoryURL = folder
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        signal(SIGPIPE, SIG_IGN)
        let question = Data(try Self.prompt(call).utf8), exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { try? FileManager.default.removeItem(at: folder); throw LLMError.failed(error.localizedDescription) }
        let pid = process.processIdentifier
        try? input.fileHandleForWriting.write(contentsOf: question)
        try? input.fileHandleForWriting.close()
        let expired = ExpiryFlag()
        let watchdog = Task { [timeout] in try await Task.sleep(for: .seconds(timeout)); expired.set(); kill(pid, SIGKILL) }
        defer { watchdog.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                DispatchQueue.global(qos: .utility).async {
                    var reader = ConnectorStream(call: call), buffer = Data()
                    reading: while reader.outcome == nil {
                        let data = output.fileHandleForReading.availableData
                        if data.isEmpty { break }
                        buffer.append(data)
                        while let newline = buffer.firstIndex(of: 10) {
                            reader.consume(Data(buffer[buffer.startIndex..<newline]))
                            buffer = Data(buffer[buffer.index(after: newline)...])
                            if reader.outcome != nil { break reading }
                        }
                    }
                    if process.isRunning { kill(pid, SIGKILL) }
                    exited.wait()
                    try? FileManager.default.removeItem(at: folder)
                    switch reader.outcome {
                    case .success(let data): done.resume(returning: .data(data))
                    case .failure(let problem): if case .tools(let names) = problem { done.resume(returning: .extraTools(names)) } else if case .error(let error) = problem { done.resume(throwing: error) }
                    case nil: done.resume(throwing: expired.isSet ? LLMError.timedOut : ConnectorError.toolFailed(call.service))
                    }
                }
            }
        } onCancel: { kill(pid, SIGKILL) }
    }
}

private final class ExpiryFlag: @unchecked Sendable {
    private let lock = NSLock(); private var on = false
    func set() { lock.withLock { on = true } }
    var isSet: Bool { lock.withLock { on } }
}

/// Follows the events of one call and stops at the first thing that is either the answer or not allowed.
struct ConnectorStream {
    enum Problem: Error { case tools(Set<String>), error(any Error) }
    let call: ConnectorCall
    private(set) var outcome: Result<Data, Problem>?
    private var expected: String?
    init(call: ConnectorCall) { self.call = call }

    mutating func consume(_ line: Data) {
        guard outcome == nil, let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        let blocks = (event["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        switch event["type"] as? String {
        case "system" where event["subtype"] as? String == "init":
            let tools = event["tools"] as? [String] ?? [], extra = ClaudeConnector.extraNames(tools)
            if !extra.isEmpty { outcome = .failure(.tools(extra)) } else if !tools.contains(call.tool) { outcome = .failure(.error(ConnectorError.notConnected(call.service))) }
        case "assistant":
            for block in blocks where block["type"] as? String == "tool_use" {
                let input = block["input"] as? [String: Any] ?? [:]
                guard block["name"] as? String == call.tool, NSDictionary(dictionary: input).isEqual(to: call.arguments) else { outcome = .failure(.error(ConnectorError.wrongCall)); return }
                expected = block["id"] as? String
            }
        case "user":
            for block in blocks where block["type"] as? String == "tool_result" {
                guard let expected, block["tool_use_id"] as? String == expected, block["is_error"] as? Bool != true else { outcome = .failure(.error(ConnectorError.toolFailed(call.service))); return }
                let text = block["content"] as? String ?? (block["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
                outcome = .success(Data(text.utf8))
            }
        case "result":
            let text = event["result"] as? String ?? ""
            outcome = .failure(.error(event["is_error"] as? Bool == true ? ClaudeCLIEngine.classify(text) : ConnectorError.toolFailed(call.service)))
        default: break
        }
    }
}
