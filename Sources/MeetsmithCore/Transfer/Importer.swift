import Foundation

public struct ImportedTranscript: Sendable, Equatable {
    public struct Line: Sendable, Equatable { public var start: Double; public var end: Double; public var speaker: String?; public var text: String }
    public var title: String
    public var lines: [Line]
}

public struct ImportError: Error, LocalizedError { public let reason: String; public var errorDescription: String? { reason } }

public enum TranscriptImporter {
    public static let extensions = ["srt", "vtt", "txt", "md", "markdown"]
    static let maximumBytes = 20_000_000

    public static func read(_ file: URL) throws -> ImportedTranscript {
        guard extensions.contains(file.pathExtension.lowercased()) else { throw ImportError(reason: tr("The file type of \(file.lastPathComponent) isn't supported", "סוג הקובץ \(file.lastPathComponent) לא נתמך")) }
        let data = try Data(contentsOf: file)
        guard data.count <= maximumBytes else { throw ImportError(reason: tr("The file \(file.lastPathComponent) is too large", "הקובץ \(file.lastPathComponent) גדול מדי")) }
        return try parse(try decode(data, name: file.lastPathComponent), title: file.deletingPathExtension().lastPathComponent)
    }

    static func decode(_ data: Data, name: String) throws -> String {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let text = String(data: data, encoding: .utf16) { return text }
        if let text = String(data: data, encoding: .utf8) { return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text }
        // Old Hebrew subtitle files are usually Windows-1255.
        let hebrew = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsHebrew.rawValue)))
        if let text = String(data: data, encoding: hebrew) { return text }
        throw ImportError(reason: tr("I couldn't read the text in the file \(name)", "לא הצלחתי לקרוא את הטקסט בקובץ \(name)"))
    }

    public static func parse(_ text: String, title: String) throws -> ImportedTranscript {
        let clean = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = clean.contains("-->") ? subtitles(clean) : plain(clean)
        guard !lines.isEmpty else { throw ImportError(reason: tr("No text found to import", "לא נמצא טקסט לייבוא")) }
        var heading = title
        if let first = clean.split(separator: "\n").first, first.hasPrefix("# ") { heading = String(first.dropFirst(2)) }
        return ImportedTranscript(title: heading, lines: lines)
    }

    private static func subtitles(_ text: String) -> [ImportedTranscript.Line] {
        var result: [ImportedTranscript.Line] = []
        for block in text.components(separatedBy: "\n\n") {
            let rows = block.split(separator: "\n").map(String.init)
            guard let index = rows.firstIndex(where: { $0.contains("-->") }) else { continue }
            let times = rows[index].components(separatedBy: "-->")
            guard times.count == 2, let start = seconds(times[0]), let end = seconds(times[1].trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? "") else { continue }
            var body = rows[(index + 1)...].joined(separator: " ")
            var speaker: String?
            if let voice = body.range(of: #"<v(?:\.[^ >]*)? ([^>]+)>"#, options: .regularExpression) { speaker = String(body[voice].dropLast().drop { $0 != " " }.dropFirst()) }
            body = body.replacingOccurrences(of: #"<[^>]+>|\{\\[^}]*\}"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if speaker == nil { (speaker, body) = splitSpeaker(body) }
            if !body.isEmpty { result.append(.init(start: start, end: max(start, end), speaker: speaker, text: body)) }
        }
        return result.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
    }

    /// Plain text keeps its own timestamps when it has them; otherwise lines follow at speaking pace.
    private static func plain(_ text: String) -> [ImportedTranscript.Line] {
        var result: [ImportedTranscript.Line] = [], clock = 0.0
        for row in text.split(separator: "\n") {
            var body = row.trimmingCharacters(in: .whitespaces)
            if body.isEmpty || body.hasPrefix("# ") || body.allSatisfy({ "-*_=".contains($0) }) { continue }
            body = body.replacingOccurrences(of: #"^(#+|[-*•]|>)\s+"#, with: "", options: .regularExpression)
            if let stamp = body.range(of: #"^[\[\(]?(\d{1,2}:)?\d{1,2}:\d{2}([.,]\d+)?[\]\)]?\s*[-–]?\s*"#, options: .regularExpression) {
                if let value = seconds(body[stamp].filter { $0.isNumber || ":.,".contains($0) }) { clock = value }
                body = String(body[stamp.upperBound...])
            }
            let (speaker, words) = splitSpeaker(body.replacingOccurrences(of: "**", with: ""))
            guard !words.isEmpty else { continue }
            let length = max(1, Double(words.split(separator: " ").count) / 2.3)
            result.append(.init(start: clock, end: clock + length, speaker: speaker, text: words))
            clock += length
        }
        return result
    }

    private static func splitSpeaker(_ text: String) -> (String?, String) {
        guard let colon = text.firstIndex(of: ":") else { return (nil, text) }
        let name = text[..<colon].trimmingCharacters(in: .whitespaces)
        let rest = text[text.index(after: colon)...]
        guard !name.isEmpty, name.count <= 30, name.split(separator: " ").count <= 4, rest.first == " ", !name.contains(where: { ".?!,".contains($0) }), !name.allSatisfy(\.isNumber) else { return (nil, text) }
        return (name, rest.trimmingCharacters(in: .whitespaces))
    }

    static func seconds(_ stamp: String) -> Double? {
        let parts = stamp.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
        guard (2...3).contains(parts.count), !parts.contains(where: { $0 == nil }) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }
}

extension Store {
    @discardableResult
    public func importTranscript(_ imported: ImportedTranscript, now: Date, myName: String = "") throws -> Note {
        let length = imported.lines.map(\.end).max() ?? 0
        let note = Note(title: imported.title, titleIsAutomatic: false, started: now.addingTimeInterval(-length), ended: now)
        let mine: Set<String> = Set(["אני", "me", myName.lowercased()].filter { !$0.isEmpty })
        try db.transaction {
            try save(note, now: now)
            try add(imported.lines.map { line in
                let isMe = line.speaker.map { mine.contains($0.lowercased()) } ?? false
                return Segment(noteID: note.id, channel: isMe ? .me : .others, speaker: isMe ? nil : line.speaker, start: line.start, end: line.end, text: line.text)
            })
        }
        return note
    }
}
