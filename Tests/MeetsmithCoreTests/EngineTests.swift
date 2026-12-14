import Foundation
import Testing
@testable import MeetsmithCore

@Suite struct EngineTests {
    let request = LLMRequest(system: "Be brief.", prompt: "Hello", model: "", maxTokens: 500)

    @Test func choices_describeThemselves() {
        for choice in EngineChoice.allCases {
            #expect(choice.isCommand == (choice.command != nil))
            #expect(choice.isCommand == (choice.keyName == nil))
            #expect(!choice.label.isEmpty)
        }
        #expect(Set(EngineChoice.allCases.compactMap(\.keyName)).count == 3)
        var settings = AppSettings()
        settings.choose(engine: .openAIAPI)
        #expect(settings.engine == .openAIAPI && settings.model == EngineChoice.openAIAPI.defaultModel)
        settings.model = "custom"
        settings.choose(engine: .openAIAPI)
        #expect(settings.model == "custom")
        settings.geminiPath = "/tmp/gemini"; settings.choose(engine: .geminiCLI)
        #expect(settings.commandPath == "/tmp/gemini" && settings.model.isEmpty)
    }

    @Test func summaryLanguage_readsOldAndNewValues() throws {
        #expect(SummaryLanguage.reading("he") == .hebrew && SummaryLanguage.reading("עברית") == .hebrew)
        #expect(SummaryLanguage.reading("השפה שבה דיברו") == .spoken && SummaryLanguage.reading("anything") == .english)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"summaryLanguage":"עברית","language":"hebrew"}"#.utf8))
        #expect(decoded.summaryLanguage == .hebrew && decoded.language == .hebrew)
    }

    @Test func language_movesOnlyUntouchedDefaults() {
        var settings = AppSettings()
        settings.language = .english; settings.transcriptLocale = "en_US"; settings.summaryLanguage = .english
        settings.consentMessage = AppSettings.consentEnglish
        settings.adopt(language: .hebrew)
        #expect(settings.language == .hebrew && settings.transcriptLocale == "he_IL" && settings.summaryLanguage == .hebrew)
        #expect(settings.consentMessage == AppSettings.consentHebrew)
        settings.transcriptLocale = "fr_FR"; settings.consentMessage = "Mine"
        settings.adopt(language: .english)
        #expect(settings.transcriptLocale == "fr_FR" && settings.consentMessage == "Mine" && settings.summaryLanguage == .english)
    }

    @Test func gemini_readsStreamEvents() {
        let state = GeminiState()
        #expect(state.consume(#"{"type":"init","session_id":"x","model":"m"}"#) == nil)
        #expect(state.consume(#"{"type":"message","role":"user","content":"Hello"}"#) == nil)
        #expect(state.consume(#"{"type":"message","role":"assistant","content":"Hi ","delta":true}"#) == "Hi ")
        #expect(state.consume(#"{"type":"message","role":"assistant","content":"there","delta":true}"#) == "there")
        #expect(state.consume(#"{"type":"result","status":"success"}"#) == nil)
        #expect(state.succeeded && state.sawText && state.problem == nil)
        let failed = GeminiState()
        _ = failed.consume(#"{"type":"result","status":"error","error":{"type":"auth","message":"Please set an Auth method"}}"#)
        #expect(failed.problem == "Please set an Auth method")
        #expect(ClaudeCLIEngine.classify(failed.problem ?? "") == .signInRequired)
    }

    @Test func commands_passTheRightFlags() {
        let gemini = GeminiCLIEngine.arguments(LLMRequest(system: "s", prompt: "p", model: "gemini-pro", maxTokens: 10))
        #expect(gemini.contains("stream-json") && gemini.contains("gemini-pro") && gemini.contains("--prompt"))
        #expect(!GeminiCLIEngine.arguments(request).contains("--model"))
        #expect(GeminiCLIEngine.input(request).contains("Be brief.") && GeminiCLIEngine.input(request).contains("Hello"))
        let codex = CodexCLIEngine.arguments(request, answerFile: URL(fileURLWithPath: "/tmp/a.txt"))
        #expect(codex.first == "exec" && codex.last == "-" && codex.contains("read-only") && codex.contains("/tmp/a.txt") && !codex.contains("--model"))
    }

    @Test func codex_readsTheAnswerFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "codex-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Stands in for codex: writes the answer to the file named after --output-last-message.
        let script = folder.appending(path: "codex")
        try "#!/bin/sh\ncat >/dev/null\nwhile [ \"$1\" != \"--output-last-message\" ]; do shift; done\nprintf 'Done.' > \"$2\"\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        #expect(try await CodexCLIEngine(executable: script, timeout: 20).complete(request) == "Done.")
    }

    @Test func apiBodies() throws {
        let openAI = try #require(try JSONSerialization.jsonObject(with: OpenAIEngine.body(request)) as? [String: Any])
        #expect(openAI["model"] as? String == EngineChoice.openAIAPI.defaultModel && openAI["stream"] as? Bool == true)
        #expect((openAI["messages"] as? [[String: Any]])?.first?["role"] as? String == "system")
        let gemini = try #require(try JSONSerialization.jsonObject(with: GeminiEngine.body(request)) as? [String: Any])
        #expect(gemini["systemInstruction"] != nil && gemini["contents"] != nil)
        #expect(EventStream.error(status: 401, body: "") == .badKey && EventStream.error(status: 429, body: "") == .rateLimited)
        #expect(EventStream.error(status: 400, body: #"[{"error":{"message":"API key not valid"}}]"#) == .badKey)
        #expect(EventStream.error(status: 500, body: #"{"error":{"message":"boom"}}"#) == .failed("boom"))
    }

    @Test func openAI_streamsFromLocalServer() async throws {
        let server = try LocalServer(response: "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\ndata: {\"choices\":[{\"delta\":{\"content\":\"Hi\"}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")
        let url = try await server.url()
        #expect(try await OpenAIEngine(key: "test-key", endpoint: url).complete(request) == "Hi")
        #expect(server.received.lowercased().contains("authorization: bearer test-key"))
        await #expect(throws: LLMError.missingKey) { try await OpenAIEngine(key: "").complete(request) }
    }

    @Test func gemini_streamsFromLocalServer() async throws {
        let server = try LocalServer(response: "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\ndata: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"Hi\"}]}}]}\n\ndata: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"!\"}]},\"finishReason\":\"STOP\"}]}\n\n")
        let url = try await server.url()
        #expect(try await GeminiEngine(key: "test-key", base: url).complete(request) == "Hi!")
        #expect(server.received.lowercased().contains("x-goog-api-key: test-key"))
    }

    @Test func features_areOpenByDefault() {
        #expect(Feature.allCases.allSatisfy { Features.allows($0) && Features.policy.limit($0) == nil })
    }
}
