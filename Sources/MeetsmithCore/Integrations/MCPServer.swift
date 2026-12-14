import Foundation

/// A read-only MCP server over stdin and stdout, for AI agents that run on this Mac.
public struct MCPServer {
    private let store: Store
    public init(store: Store) { self.store = store }

    private static func tool(_ name: String, _ description: String, _ properties: [String: [String: String]] = [:], required: [String] = []) -> [String: Any] {
        ["name": name, "description": description, "inputSchema": ["type": "object", "properties": properties, "required": required] as [String: Any], "annotations": ["readOnlyHint": true]]
    }
    private static let noteID = ["note_id": ["type": "string", "description": "Note id"]]
    static var tools: [[String: Any]] { [
        tool("list_notes", "List recent meeting notes, newest first", ["limit": ["type": "integer", "description": "1 to 200, default 30"]]),
        tool("search_notes", "Search titles, summaries, personal notes and transcripts", ["query": ["type": "string", "description": "Words to find, Hebrew or English"]], required: ["query"]),
        tool("get_note", "Read one note: details, personal note and summary", noteID, required: ["note_id"]),
        tool("get_transcript", "Read the transcript of one note", noteID, required: ["note_id"]),
        tool("list_folders", "List folders"),
        tool("list_tasks", "List open tasks from meetings"),
    ] }

    /// Returns nil for notifications, which get no answer.
    public func handle(_ line: String) -> String? {
        guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return reply(id: NSNull(), error: (-32700, "Parse error")) }
        guard let id = message["id"], !(id is NSNull) else { return nil }
        guard let method = message["method"] as? String else { return reply(id: id, error: (-32600, "Invalid request")) }
        let parameters = message["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            return reply(id: id, result: ["protocolVersion": parameters["protocolVersion"] as? String ?? "2025-06-18", "capabilities": ["tools": [String: Any]()],
                                          "serverInfo": ["name": "meetsmith", "version": "1.0"]])
        case "ping": return reply(id: id, result: [:])
        case "tools/list": return reply(id: id, result: ["tools": Self.tools])
        case "tools/call":
            let name = parameters["name"] as? String ?? ""
            guard Self.tools.contains(where: { $0["name"] as? String == name }) else { return reply(id: id, error: (-32602, "Unknown tool: \(name)")) }
            do { return reply(id: id, result: ["content": [["type": "text", "text": try call(name, parameters["arguments"] as? [String: Any] ?? [:])]], "isError": false]) } catch {
                return reply(id: id, result: ["content": [["type": "text", "text": error.localizedDescription]], "isError": true])
            }
        default: return reply(id: id, error: (-32601, "Method not found"))
        }
    }

    public func run() {
        while let line = readLine(strippingNewline: true) {
            if line.isEmpty { continue }
            if let answer = handle(line) { FileHandle.standardOutput.write(Data((answer + "\n").utf8)) }
        }
    }

    private func call(_ name: String, _ arguments: [String: Any]) throws -> String {
        func note() throws -> Note {
            guard let id = arguments["note_id"] as? String, let note = try store.note(id), note.deletedAt == nil else { throw WebhookError(reason: "Note not found") }
            return note
        }
        func line(_ note: Note) -> String { "\(note.id) | \(Clock.shortDate(note.started)) \(Clock.time(note.started)) | \(note.displayTitle)" }
        switch name {
        case "list_notes": return try store.notes().prefix(min(200, max(1, arguments["limit"] as? Int ?? 30))).map(line).joined(separator: "\n")
        case "search_notes":
            let hits = try store.search(arguments["query"] as? String ?? "")
            return hits.isEmpty ? "No results" : hits.map { "\($0.noteID) | \(Clock.shortDate($0.started)) | \($0.title) | \($0.snippet)" }.joined(separator: "\n")
        case "get_note": let note = try note(); return Exporter.markdown(note: note, summary: try store.summaries(noteID: note.id).last)
        case "get_transcript":
            let note = try note(), segments = try store.segments(noteID: note.id)
            return segments.isEmpty ? (note.transcriptDeletedAt == nil ? "No transcript" : "The transcript was deleted") : Exporter.transcript(segments)
        case "list_folders": return try store.folders().map { "\($0.id) | \($0.name)" }.joined(separator: "\n")
        default: return try store.tasks().filter { !$0.done }.map { "\($0.text)\($0.owner.map { " (\($0))" } ?? "") | \($0.noteID ?? "")" }.joined(separator: "\n")
        }
    }

    private func reply(id: Any, result: [String: Any]) -> String { encode(["jsonrpc": "2.0", "id": id, "result": result]) }
    private func reply(id: Any, error: (Int, String)) -> String { encode(["jsonrpc": "2.0", "id": id, "error": ["code": error.0, "message": error.1] as [String: Any]]) }
    private func encode(_ object: [String: Any]) -> String { (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) } ?? "{}" }
}
