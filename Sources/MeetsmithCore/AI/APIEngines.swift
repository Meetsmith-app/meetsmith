import Foundation

/// Reads a server-sent event stream: each `data:` line goes to `event`, which returns text to show or throws.
enum EventStream {
    static func run(_ call: URLRequest, session: URLSession, failure: @escaping @Sendable (Int, String) -> LLMError,
                    event: @escaping @Sendable (String) throws -> String?, finished: @escaping @Sendable () -> Bool) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: call)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        var text = ""
                        for try await line in bytes.lines { text += line; if text.count > 2000 { break } }
                        throw failure(status, text)
                    }
                    for try await line in bytes.lines where line.hasPrefix("data:") {
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if let text = try event(payload) { continuation.yield(text) }
                    }
                    guard finished() else { throw LLMError.failed(tr("The connection closed in the middle of the answer", "החיבור נסגר באמצע התשובה")) }
                    continuation.finish()
                } catch let error as URLError {
                    let code: LLMError = switch error.code {
                    case .timedOut: .timedOut
                    case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: .offline
                    default: .failed(error.localizedDescription)
                    }
                    continuation.finish(throwing: code)
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func message(in body: String) -> String? {
        let object = try? JSONSerialization.jsonObject(with: Data(body.utf8))
        if let list = object as? [[String: Any]] { return (list.first?["error"] as? [String: Any])?["message"] as? String }
        return ((object as? [String: Any])?["error"] as? [String: Any])?["message"] as? String
    }

    static func error(status: Int, body: String) -> LLMError {
        switch status {
        case 401, 403: return .badKey
        case 429, 503, 529: return .rateLimited
        case 400 where body.localizedCaseInsensitiveContains("api key not valid") || body.localizedCaseInsensitiveContains("api_key_invalid"): return .badKey
        default: return .failed(message(in: body) ?? tr("Code \(status)", "קוד \(status)"))
        }
    }
}

final class StreamFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

/// Google's Gemini API with the user's own key.
public struct GeminiEngine: LLMEngine {
    public static let keyName = "gemini-api-key"
    private let key: String
    private let base: URL
    private let session: URLSession
    public init(key: String, base: URL = URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!, session: URLSession = .shared) { // literal, always valid
        self.key = key; self.base = base; self.session = session
    }

    static func body(_ request: LLMRequest) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["systemInstruction": ["parts": [["text": request.system]]],
                                                    "contents": [["role": "user", "parts": [["text": request.prompt]]]]])
    }

    public func stream(_ request: LLMRequest) -> AsyncThrowingStream<String, any Error> {
        guard !key.isEmpty else { return AsyncThrowingStream { $0.finish(throwing: LLMError.missingKey) } }
        let model = request.model.isEmpty ? EngineChoice.geminiAPI.defaultModel : request.model
        var call = URLRequest(url: base.appending(path: "\(model):streamGenerateContent").appending(queryItems: [URLQueryItem(name: "alt", value: "sse")]), timeoutInterval: 180)
        call.httpMethod = "POST"
        call.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        call.setValue("application/json", forHTTPHeaderField: "content-type")
        call.httpBody = try? Self.body(request)
        let done = StreamFlag()
        return EventStream.run(call, session: session, failure: EventStream.error, event: { payload in
            guard let event = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return nil }
            if let problem = (event["error"] as? [String: Any])?["message"] as? String { throw LLMError.failed(problem) }
            if (event["promptFeedback"] as? [String: Any])?["blockReason"] != nil { throw LLMError.refused }
            guard let candidate = (event["candidates"] as? [[String: Any]])?.first else { return nil }
            switch candidate["finishReason"] as? String {
            case "MAX_TOKENS": throw LLMError.truncated
            case "SAFETY", "PROHIBITED_CONTENT", "BLOCKLIST", "RECITATION": throw LLMError.refused
            case .some: done.set()
            case nil: break
            }
            let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            let text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
            return text.isEmpty ? nil : text
        }, finished: { done.isSet })
    }
}

/// OpenAI's API with the user's own key.
public struct OpenAIEngine: LLMEngine {
    public static let keyName = "openai-api-key"
    private let key: String
    private let endpoint: URL
    private let session: URLSession
    public init(key: String, endpoint: URL = URL(string: "https://api.openai.com/v1/chat/completions")!, session: URLSession = .shared) { // literal, always valid
        self.key = key; self.endpoint = endpoint; self.session = session
    }

    static func body(_ request: LLMRequest) throws -> Data {
        let model = request.model.isEmpty ? EngineChoice.openAIAPI.defaultModel : request.model
        return try JSONSerialization.data(withJSONObject: ["model": model, "stream": true,
                                                           "messages": [["role": "system", "content": request.system], ["role": "user", "content": request.prompt]]])
    }

    public func stream(_ request: LLMRequest) -> AsyncThrowingStream<String, any Error> {
        guard !key.isEmpty else { return AsyncThrowingStream { $0.finish(throwing: LLMError.missingKey) } }
        var call = URLRequest(url: endpoint, timeoutInterval: 180)
        call.httpMethod = "POST"
        call.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        call.setValue("application/json", forHTTPHeaderField: "content-type")
        call.httpBody = try? Self.body(request)
        let done = StreamFlag()
        return EventStream.run(call, session: session, failure: EventStream.error, event: { payload in
            if payload == "[DONE]" { done.set(); return nil }
            guard let event = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return nil }
            if let problem = (event["error"] as? [String: Any])?["message"] as? String { throw LLMError.failed(problem) }
            guard let choice = (event["choices"] as? [[String: Any]])?.first else { return nil }
            switch choice["finish_reason"] as? String {
            case "length": throw LLMError.truncated
            case "content_filter": throw LLMError.refused
            default: break
            }
            let delta = choice["delta"] as? [String: Any]
            if let refusal = delta?["refusal"] as? String, !refusal.isEmpty { throw LLMError.refused }
            return delta?["content"] as? String
        }, finished: { done.isSet })
    }
}
