import Foundation
import Security

public protocol SecretStore: Sendable {
    func read(_ name: String) -> String?
    func write(_ name: String, _ value: String?) throws
}

/// Only this app's own items, under its own service name.
public struct KeychainStore: SecretStore {
    private let service = "app.meetsmith.mac"
    public init() {}
    private func query(_ name: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name] }
    public func read(_ name: String) -> String? {
        var request = query(name)
        request[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    public func write(_ name: String, _ value: String?) throws {
        SecItemDelete(query(name) as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var item = query(name)
        item[kSecValueData] = Data(value.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw LLMError.failed(tr("Saving to the Keychain failed (\(status))", "שמירה ב-Keychain נכשלה (\(status))")) }
    }
}

/// Secrets in a private file inside a test home folder, so tests never touch the user's Keychain.
public final class FileSecretStore: SecretStore {
    private let folder: URL
    public init(folder: URL) { self.folder = folder }
    public func read(_ name: String) -> String? { try? String(contentsOf: folder.appending(path: ".secret-\(name)"), encoding: .utf8) }
    public func write(_ name: String, _ value: String?) throws {
        let file = folder.appending(path: ".secret-\(name)")
        guard let value else { try? FileManager.default.removeItem(at: file); return }
        try Data(value.utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

public struct AnthropicEngine: LLMEngine {
    public static let keyName = "anthropic-api-key"
    private let key: String
    private let endpoint: URL
    private let session: URLSession
    public init(key: String, endpoint: URL = URL(string: "https://api.anthropic.com/v1/messages")!, session: URLSession = .shared) { // literal, always valid
        self.key = key; self.endpoint = endpoint; self.session = session
    }

    static func body(_ request: LLMRequest) throws -> Data {
        // Aliases belong to the command line tool; the API needs full model names.
        let model = ["sonnet": "claude-sonnet-5-5", "opus": "claude-opus-5-5"][request.model] ?? request.model
        return try JSONSerialization.data(withJSONObject: ["model": model, "max_tokens": request.maxTokens, "stream": true, "system": request.system,
                                                           "messages": [["role": "user", "content": request.prompt]]])
    }

    public func stream(_ request: LLMRequest) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard !key.isEmpty else { throw LLMError.missingKey }
                    var call = URLRequest(url: endpoint, timeoutInterval: 180)
                    call.httpMethod = "POST"
                    call.setValue(key, forHTTPHeaderField: "x-api-key")
                    call.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                    call.setValue("application/json", forHTTPHeaderField: "content-type")
                    call.httpBody = try Self.body(request)
                    let (bytes, response) = try await session.bytes(for: call)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        var text = ""
                        for try await line in bytes.lines { text += line; if text.count > 2000 { break } }
                        throw Self.error(status: status, body: text)
                    }
                    var finished = false
                    for try await line in bytes.lines where line.hasPrefix("data:") {
                        guard let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { continue }
                        let delta = event["delta"] as? [String: Any]
                        switch event["type"] as? String {
                        case "content_block_delta": if let text = delta?["text"] as? String { continuation.yield(text) }
                        case "message_delta":
                            if delta?["stop_reason"] as? String == "refusal" { throw LLMError.refused }
                            if delta?["stop_reason"] as? String == "max_tokens" { throw LLMError.truncated }
                        case "message_stop": finished = true
                        case "error": throw LLMError.failed((event["error"] as? [String: Any])?["message"] as? String ?? tr("Server error", "שגיאת שרת"))
                        default: break
                        }
                    }
                    guard finished else { throw LLMError.failed(tr("The connection closed in the middle of the answer", "החיבור נסגר באמצע התשובה")) }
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

    static func error(status: Int, body: String) -> LLMError {
        switch status {
        case 401, 403: return .badKey
        case 429, 529: return .rateLimited
        default:
            let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
            return .failed((object?["error"] as? [String: Any])?["message"] as? String ?? tr("Code \(status)", "קוד \(status)"))
        }
    }
}
