import Foundation
import Network
import Testing
@testable import MeetsmithCore

/// Answers every connection on 127.0.0.1 with one fixed response.
final class LocalServer: @unchecked Sendable {
    private let listener: NWListener
    private let lock = NSLock()
    private var data = Data()
    private var count = 0
    var received: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
    var connections: Int { lock.withLock { count } }

    init(response: String) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            self?.lock.withLock { self?.count += 1 }
            connection.start(queue: .global())
            self?.read(connection, response: response, so: Data())
        }
        listener.start(queue: .global())
    }
    private func read(_ connection: NWConnection, response: String, so far: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] more, _, done, _ in
            let all = far + (more ?? Data())
            let text = String(decoding: all, as: UTF8.self)
            let length = text.range(of: #"(?i)content-length: (\d+)"#, options: .regularExpression).flatMap { Int(text[$0].filter(\.isNumber)) } ?? 0
            if let head = all.range(of: Data("\r\n\r\n".utf8)), all.count - head.upperBound >= length || done {
                self?.lock.withLock { self?.data += all }
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            } else if !done { self?.read(connection, response: response, so: all) }
        }
    }
    func url() async throws -> URL {
        _ = await waitUntil { (self.listener.port?.rawValue ?? 0) != 0 }
        return try #require(URL(string: "http://127.0.0.1:\(listener.port?.rawValue ?? 0)/hook"))
    }
    deinit { listener.cancel() }
}

@Suite struct IntegrationTests {
    @Test func f47_ruleRunsOnceAndFailureIsVisible() async throws {
        let store = try freshStore(), folder = Folder(name: "לקוחות"); try store.save(folder)
        let note = try makeNote(store, "א", event: event("e", at: base)), other = try makeNote(store, "ב")
        let rule = Automation(name: "דנה", filter: .guest("dana@client.com"), action: .addToFolder(folder.id)); try store.save(rule)
        let broken = Automation(name: "שבור", filter: .everyMeeting, action: .webhook("http://127.0.0.1:1/x")); try store.save(broken)
        let runner = AutomationRunner(store: store)
        let runs = await runner.run(noteID: note.id, now: base)
        #expect(try store.folders(ofNote: note.id) == [folder.id])
        #expect(runs.first { $0.automationID == broken.id }?.error?.contains("השליחה נכשלה") == true && runs.first { $0.automationID == rule.id }?.error == nil)
        try store.removeNote(note.id, fromFolder: folder.id)
        _ = await runner.run(noteID: note.id, now: base)
        #expect(try store.folders(ofNote: note.id).isEmpty)
        _ = await runner.run(noteID: other.id, now: base)
        #expect(try store.folders(ofNote: other.id).isEmpty)
        try store.addNote(note.id, toFolder: folder.id); try store.deleteAutomation(rule.id)
        #expect(try store.folders(ofNote: note.id) == [folder.id])
        var locked = broken; locked.locked = true; try store.save(locked)
        #expect(throws: DatabaseError.self) { try store.deleteAutomation(broken.id) }
        locked.locked = false; try store.save(locked); try store.deleteAutomation(broken.id)
    }

    @Test func f35_webhookPayloadReachesLocalListener() async throws {
        let store = try freshStore(), note = try makeNote(store, "שלום", lines: [(.me, "תמלול פרטי")]); _ = try summary(store, note, line: "עיקרי", action: "לבצע")
        let server = try LocalServer(response: "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"), url = try await server.url()
        try store.save(Automation(name: "ו", filter: .everyMeeting, action: .webhook(url.absoluteString)))
        let runs = await AutomationRunner(store: store).run(noteID: note.id, now: base)
        #expect(runs.map(\.error) == [nil])
        let body = try #require(server.received.components(separatedBy: "\r\n\r\n").last), object = try #require(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        #expect(object["title"] as? String == "שלום" && (object["text"] as? String)?.contains("עיקרי") == true && !body.contains("תמלול פרטי"))
        #expect(throws: WebhookError.self) { try HTTPWebhook.validate("http://example.com/x") }
        #expect(throws: WebhookError.self) { try HTTPWebhook.validate("file:///etc/passwd") }
        let bad = try LocalServer(response: "HTTP/1.1 500 X\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        await #expect(throws: WebhookError.self) { try await HTTPWebhook().send(Data(), to: try await bad.url()) }
    }

    @Test func f35_markdownFolderReplacesOwnFile() throws {
        let store = try freshStore(), folder = store.home.appending(path: "md"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var note = try makeNote(store, "א/ב"); let twin = try makeNote(store, "א/ב")
        try MarkdownFolder.write(note: note, summary: nil, to: folder); try MarkdownFolder.write(note: twin, summary: nil, to: folder)
        note.title = "חדש"; try MarkdownFolder.write(note: note, summary: nil, to: folder)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.count == 2 && names.contains { $0.contains("חדש") })
        #expect(throws: WebhookError.self) { try MarkdownFolder.write(note: note, summary: nil, to: folder.appending(path: "missing")) }
    }

    @Test func f35_mcpServerIsReadOnly() throws {
        let store = try freshStore(), note = try makeNote(store, "תקציב", lines: [(.me, "בתקציב חסר")])
        let server = MCPServer(store: try Store(home: store.home, readOnly: true))
        #expect(server.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect(server.handle(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#)?.contains("\"meetsmith\"") == true)
        #expect(server.handle(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)?.contains("search_notes") == true)
        #expect(server.handle(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"search_notes","arguments":{"query":"תקציב"}}}"#)?.contains(note.id) == true)
        #expect(server.handle("{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"tools/call\",\"params\":{\"name\":\"get_transcript\",\"arguments\":{\"note_id\":\"\(note.id)\"}}}")?.contains("בתקציב חסר") == true)
        #expect(server.handle(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"delete_note"}}"#)?.contains("Unknown tool") == true)
        #expect(server.handle("garbage")?.contains("-32700") == true)
        #expect(throws: DatabaseError.self) { try Store(home: store.home, readOnly: true).moveToTrash(note.id) }
    }
}
