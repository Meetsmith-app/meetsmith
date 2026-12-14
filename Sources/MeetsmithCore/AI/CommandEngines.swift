import Foundation

/// Where to look for a command-line tool when the user hasn't given a path.
enum CommandSearch {
    static func locate(_ name: String, custom: String = "") -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let places = [custom, "\(home)/.local/bin/\(name)", "/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)",
                      "\(home)/.npm-global/bin/\(name)", "\(home)/.bun/bin/\(name)", "\(home)/.volta/bin/\(name)"]
        return places.first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// Only what a tool needs to find its own sign-in.
    static func environment(extra: [String: String] = [:]) -> [String: String] {
        let current = ProcessInfo.processInfo.environment
        var clean = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin", "LANG": "en_US.UTF-8", "NO_COLOR": "1"]
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR", "SHELL"] { clean[key] = current[key] }
        if let home = current["HOME"] { clean["PATH"] = "\(home)/.local/bin:" + (clean["PATH"] ?? "") }
        return clean.merging(extra) { _, new in new }
    }
}

/// Runs a command once: the prompt goes in on standard input, and each line of output goes to `line`.
/// `finish` turns the run into a result once the command has exited.
struct CommandRun: Sendable {
    let executable: URL
    let arguments: [String]
    let input: String
    let timeout: TimeInterval
    let folder: URL

    func stream(line: @escaping @Sendable (String) -> String?,
                finish: @escaping @Sendable (_ status: Int32, _ errors: String) -> Result<String?, LLMError>) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            guard FileManager.default.isExecutableFile(atPath: executable.path) else { continuation.finish(throwing: LLMError.notInstalled); return }
            let process = Process(), stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
            let exited = DispatchSemaphore(value: 0)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                process.executableURL = executable
                process.arguments = arguments
                process.environment = CommandSearch.environment()
                process.currentDirectoryURL = folder
                process.standardInput = stdin; process.standardOutput = stdout; process.standardError = stderr
                signal(SIGPIPE, SIG_IGN)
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
            let text = input
            DispatchQueue.global(qos: .userInitiated).async {
                try? stdin.fileHandleForWriting.write(contentsOf: Data(text.utf8))
                try? stdin.fileHandleForWriting.close()
            }
            let errorText = ErrorText()
            stderr.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil } else { errorText.append(data) }
            }
            let folder = folder
            DispatchQueue.global(qos: .userInitiated).async {
                var buffer = Data()
                while true {
                    let data = stdout.fileHandleForReading.availableData
                    if data.isEmpty { break }
                    buffer.append(data)
                    while let newline = buffer.firstIndex(of: 10) {
                        if let piece = line(String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)) { continuation.yield(piece) }
                        buffer = Data(buffer[buffer.index(after: newline)...])
                    }
                }
                if !buffer.isEmpty, let piece = line(String(decoding: buffer, as: UTF8.self)) { continuation.yield(piece) }
                exited.wait()
                watchdog.cancel()
                let outcome = finish(process.terminationStatus, errorText.value)
                try? FileManager.default.removeItem(at: folder)
                switch outcome {
                case .success(let last): if let last, !last.isEmpty { continuation.yield(last) }; continuation.finish()
                case .failure(let error): continuation.finish(throwing: error)
                }
            }
        }
    }
}

/// The user's own Gemini CLI in headless mode. The instructions travel with the input, since the tool has no system prompt flag.
public struct GeminiCLIEngine: LLMEngine {
    public let executable: URL
    public let timeout: TimeInterval
    public init(executable: URL, timeout: TimeInterval = 240) { self.executable = executable; self.timeout = timeout }
    public static func locate(custom: String = "") -> URL? { CommandSearch.locate("gemini", custom: custom) }

    static func arguments(_ request: LLMRequest) -> [String] {
        var list = ["--output-format", "stream-json", "--approval-mode", "default"]
        if !request.model.isEmpty { list += ["--model", request.model] }
        return list + ["--prompt", "Follow the INSTRUCTIONS section of the input above exactly, using only the MATERIAL section. Reply with the answer only."]
    }

    static func input(_ request: LLMRequest) -> String { "INSTRUCTIONS\n\(request.system)\n\nMATERIAL\n\(request.prompt)" }

    public func stream(_ request: LLMRequest) -> AsyncThrowingStream<String, any Error> {
        let state = GeminiState()
        let run = CommandRun(executable: executable, arguments: Self.arguments(request), input: Self.input(request), timeout: timeout,
                             folder: FileManager.default.temporaryDirectory.appending(path: "meetsmith-gemini-\(UUID().uuidString)"))
        return run.stream(line: { state.consume($0) }, finish: { status, errors in
            if let problem = state.problem { return .failure(ClaudeCLIEngine.classify(problem)) }
            if state.succeeded || (status == 0 && state.sawText) { return .success(nil) }
            return .failure(ClaudeCLIEngine.classify(errors.isEmpty ? tr("Exit code \(status)", "קוד יציאה \(status)") : errors))
        })
    }
}

/// Reads the line-delimited events of Gemini CLI's `--output-format stream-json`.
final class GeminiState: @unchecked Sendable {
    private let lock = NSLock()
    private var _sawText = false, _succeeded = false, _problem: String?
    var sawText: Bool { lock.withLock { _sawText } }
    var succeeded: Bool { lock.withLock { _succeeded } }
    var problem: String? { lock.withLock { _problem } }

    func consume(_ line: String) -> String? {
        guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let type = event["type"] as? String else { return nil }
        return lock.withLock {
            switch type {
            case "message":
                guard event["role"] as? String == "assistant", let text = event["content"] as? String, !text.isEmpty else { return nil }
                _sawText = true
                return text
            case "error":
                if event["severity"] as? String == "error" { _problem = event["message"] as? String }
                return nil
            case "result":
                if event["status"] as? String == "success" { _succeeded = true }
                else { _problem = ((event["error"] as? [String: Any])?["message"] as? String) ?? _problem ?? tr("Unknown error", "שגיאה לא ידועה") }
                return nil
            default: return nil
            }
        }
    }
}

/// The user's own Codex CLI, run once with a read-only sandbox and no saved session. Codex gives the answer when it finishes.
public struct CodexCLIEngine: LLMEngine {
    public let executable: URL
    public let timeout: TimeInterval
    public init(executable: URL, timeout: TimeInterval = 300) { self.executable = executable; self.timeout = timeout }
    public static func locate(custom: String = "") -> URL? { CommandSearch.locate("codex", custom: custom) }

    static func arguments(_ request: LLMRequest, answerFile: URL) -> [String] {
        var list = ["exec", "--skip-git-repo-check", "--ephemeral", "--sandbox", "read-only", "--color", "never", "--output-last-message", answerFile.path]
        if !request.model.isEmpty { list += ["--model", request.model] }
        return list + ["-"]
    }

    static func input(_ request: LLMRequest) -> String {
        "Do not run commands or edit files. Answer in text only.\n\nINSTRUCTIONS\n\(request.system)\n\nMATERIAL\n\(request.prompt)"
    }

    public func stream(_ request: LLMRequest) -> AsyncThrowingStream<String, any Error> {
        let folder = FileManager.default.temporaryDirectory.appending(path: "meetsmith-codex-\(UUID().uuidString)")
        let answerFile = folder.appending(path: "answer.txt")
        let run = CommandRun(executable: executable, arguments: Self.arguments(request, answerFile: answerFile), input: Self.input(request), timeout: timeout, folder: folder)
        return run.stream(line: { _ in nil }, finish: { status, errors in
            let answer = (try? String(contentsOf: answerFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if status == 0, !answer.isEmpty { return .success(answer) }
            return .failure(ClaudeCLIEngine.classify(errors.isEmpty ? tr("Exit code \(status)", "קוד יציאה \(status)") : errors))
        })
    }
}
