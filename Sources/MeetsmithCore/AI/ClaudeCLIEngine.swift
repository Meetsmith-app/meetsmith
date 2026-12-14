import Foundation

/// Runs the user's own `claude` command in print mode with no tools, no settings and no saved session.
public struct ClaudeCLIEngine: LLMEngine {
    public let executable: URL
    public let timeout: TimeInterval
    public init(executable: URL, timeout: TimeInterval = 240) { self.executable = executable; self.timeout = timeout }

    public static func locate(custom: String = "") -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ([custom] + ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", "\(home)/.claude/local/claude"])
            .first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    static func arguments(_ request: LLMRequest) -> [String] {
        ["-p", "--model", request.model, "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--no-session-persistence",
         "--system-prompt", request.system, "--output-format", "stream-json", "--include-partial-messages", "--verbose"]
    }

    /// Only what the command needs to find its own sign-in. Nothing from a surrounding Claude session leaks in.
    static func environment() -> [String: String] {
        let current = ProcessInfo.processInfo.environment
        var clean = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin", "LANG": "en_US.UTF-8", "DISABLE_AUTOUPDATER": "1"]
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR", "SHELL"] { clean[key] = current[key] }
        return clean
    }

    public func stream(_ request: LLMRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            guard FileManager.default.isExecutableFile(atPath: executable.path) else { continuation.finish(throwing: LLMError.notInstalled); return }
            let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
            let exited = DispatchSemaphore(value: 0) // waitUntilExit can miss an exit when called off the launching thread
            let folder = FileManager.default.temporaryDirectory.appending(path: "meetsmith-claude-\(UUID().uuidString)")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                process.executableURL = executable
                process.arguments = Self.arguments(request)
                process.environment = Self.environment()
                process.currentDirectoryURL = folder
                process.standardInput = input; process.standardOutput = output; process.standardError = errors
                signal(SIGPIPE, SIG_IGN) // the command may exit before reading its input
                process.terminationHandler = { _ in exited.signal() }
                try process.run()
            } catch {
                try? FileManager.default.removeItem(at: folder)
                continuation.finish(throwing: LLMError.failed(error.localizedDescription))
                return
            }
            let box = ProcessBox(process)
            let watchdog = Task { try await Task.sleep(for: .seconds(timeout)); box.stop(); continuation.finish(throwing: LLMError.timedOut) }
            continuation.onTermination = { reason in if case .cancelled = reason { box.stop() } }

            DispatchQueue.global(qos: .userInitiated).async {
                try? input.fileHandleForWriting.write(contentsOf: Data(request.prompt.utf8))
                try? input.fileHandleForWriting.close()
            }
            let errorText = ErrorText()
            errors.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil } else { errorText.append(data) }
            }
            DispatchQueue.global(qos: .userInitiated).async {
                var parser = StreamJSONParser(), buffer = Data()
                while true {
                    let data = output.fileHandleForReading.availableData
                    if data.isEmpty { break }
                    buffer.append(data)
                    while let newline = buffer.firstIndex(of: 10) {
                        if let piece = parser.consume(Data(buffer[buffer.startIndex..<newline])) { continuation.yield(piece) }
                        buffer = Data(buffer[buffer.index(after: newline)...])
                    }
                }
                if !buffer.isEmpty, let piece = parser.consume(buffer) { continuation.yield(piece) }
                exited.wait()
                watchdog.cancel()
                try? FileManager.default.removeItem(at: folder)
                switch parser.result {
                case .success: continuation.finish()
                case .failure(let error): continuation.finish(throwing: error)
                case nil: continuation.finish(throwing: Self.classify(errorText.value.isEmpty ? tr("Exit code \(process.terminationStatus)", "קוד יציאה \(process.terminationStatus)") : errorText.value))
                }
            }
        }
    }

    static func classify(_ message: String) -> LLMError {
        let text = message.lowercased()
        func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }
        if has("/login", "not logged in", "oauth", "authentication", "401", "invalid api key", "expired", "codex login", "auth method", "gemini_api_key", "not authenticated", "please log in") { return .signInRequired }
        if has("rate limit", "usage limit", "session limit", "weekly limit", "429", "overloaded", "529", "hit your limit", "hit your session") { return .rateLimited }
        if has("enotfound", "econnrefused", "network", "fetch failed", "connection error", "unable to connect", "etimedout") { return .offline }
        return .failed(String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)))
    }
}

final class ProcessBox: @unchecked Sendable {
    private let process: Process
    init(_ process: Process) { self.process = process }
    func stop() { if process.isRunning { process.terminate() } }
}

final class ErrorText: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ more: Data) { lock.withLock { if data.count < 20_000 { data.append(more) } } }
    var value: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
}

/// Reads the line-delimited events of `--output-format stream-json`.
struct StreamJSONParser {
    private(set) var result: Result<Void, LLMError>?
    private var sawPartial = false
    private var stopReason: String?

    mutating func consume(_ line: Data) -> String? {
        guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let type = event["type"] as? String else { return nil }
        switch type {
        case "stream_event":
            guard let inner = event["event"] as? [String: Any] else { return nil }
            if let delta = inner["delta"] as? [String: Any] {
                if let reason = delta["stop_reason"] as? String { stopReason = reason }
                if delta["type"] as? String == "text_delta", let text = delta["text"] as? String { sawPartial = true; return text }
            }
            return nil
        case "assistant":
            guard let message = event["message"] as? [String: Any] else { return nil }
            if let reason = message["stop_reason"] as? String { stopReason = reason }
            if event["error"] != nil || sawPartial { return nil }
            let blocks = message["content"] as? [[String: Any]] ?? []
            let text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined()
            return text.isEmpty ? nil : text
        case "result":
            let reason = event["stop_reason"] as? String ?? stopReason
            if event["is_error"] as? Bool == true || (event["subtype"] as? String).map({ $0 != "success" }) == true {
                result = .failure(ClaudeCLIEngine.classify(event["result"] as? String ?? event["subtype"] as? String ?? tr("Unknown error", "שגיאה לא ידועה")))
            } else if reason == "refusal" { result = .failure(.refused) } else if reason == "max_tokens" { result = .failure(.truncated) } else { result = .success(()) }
            return nil
        default: return nil
        }
    }
}
