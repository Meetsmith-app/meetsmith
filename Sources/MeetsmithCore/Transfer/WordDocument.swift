import Foundation

/// A small .docx writer with real right-to-left paragraphs, runs, lists and section.
public enum WordDocument {
    public static func make(note: Note, summary: Summary?) -> Data {
        var body = paragraph(note.displayTitle, style: "Title") + paragraph(Exporter.details(note), style: "Subtitle")
        for section in summary?.sections ?? [] { body += paragraph(section.heading, style: "Heading1") + section.lines.map { paragraph($0.text, bullet: true) }.joined() }
        if let actions = summary?.actions, !actions.isEmpty {
            body += paragraph(tr("Tasks", "משימות"), style: "Heading1")
            for item in actions {
                body += paragraph((item.owner.map { " (\($0))" } ?? "") + (item.detail.isEmpty ? "" : ": \(item.detail)"), bullet: true, boldPrefix: item.action)
            }
        }
        if !note.personalNote.isEmpty { body += paragraph(tr("My note", "הפתק שלי"), style: "Heading1") + note.personalNote.components(separatedBy: "\n").map { personalLine($0) }.joined() }
        let document = xml("""
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>\(body)<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>\
        <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/><w:bidi/></w:sectPr></w:body></w:document>
        """)
        return ZipArchive.make([("[Content_Types].xml", contentTypes), ("_rels/.rels", relations), ("word/document.xml", document), ("word/styles.xml", styles),
                                ("word/numbering.xml", numbering), ("word/_rels/document.xml.rels", documentRelations)].map { ($0.0, Data($0.1.utf8)) })
    }

    private static func personalLine(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") { return paragraph(String(trimmed.dropFirst(2)), bullet: true) }
        if let heading = trimmed.range(of: #"^#{1,3} "#, options: .regularExpression) { return paragraph(String(trimmed[heading.upperBound...]), style: "Heading2") }
        return paragraph(line)
    }

    static func paragraph(_ text: String, style: String? = nil, bullet: Bool = false, boldPrefix: String? = nil) -> String {
        let rtl = HebrewText.direction((boldPrefix ?? "") + text) == .rtl
        var properties = style.map { "<w:pStyle w:val=\"\($0)\"/>" } ?? (bullet ? "<w:pStyle w:val=\"ListParagraph\"/>" : "")
        if bullet { properties += "<w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"1\"/></w:numPr>" }
        // Direction is written on every Hebrew paragraph and never in a style, so an English paragraph has nothing to undo.
        if rtl { properties += "<w:bidi/>" }
        return "<w:p><w:pPr>\(properties)</w:pPr>\(boldPrefix.map { runs($0, rtl: rtl, bold: true) } ?? "")\(runs(text, rtl: rtl, bold: false))</w:p>"
    }

    /// Latin words inside a Hebrew line become their own left-to-right runs; everything else stays in right-to-left runs.
    static func runs(_ text: String, rtl: Bool, bold: Bool) -> String {
        guard !text.isEmpty else { return "" }
        let weight = bold ? "<w:b/><w:bCs/>" : ""
        func run(_ part: String, rightToLeft: Bool) -> String {
            "<w:r><w:rPr>\(weight)\(rightToLeft ? "<w:rtl/>" : "")</w:rPr><w:t xml:space=\"preserve\">\(Exporter.escape(part.filter { $0.unicodeScalars.allSatisfy { $0.value >= 32 || $0.value == 9 } }))</w:t></w:r>"
        }
        guard rtl, let expression = try? NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9@:/._%+\-]*(?:[ ]+[A-Za-z][A-Za-z0-9@:/._%+\-]*)*"#) else { return run(text, rightToLeft: rtl) }
        var result = "", cursor = text.startIndex
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard var range = Range(match.range, in: text) else { continue }
            while range.upperBound > range.lowerBound, let last = text[range].last, ".:-".contains(last) { range = range.lowerBound..<text.index(before: range.upperBound) } // closing punctuation belongs to the Hebrew sentence
            if cursor < range.lowerBound { result += run(String(text[cursor..<range.lowerBound]), rightToLeft: true) }
            result += run(String(text[range]), rightToLeft: false)
            cursor = range.upperBound
        }
        if cursor < text.endIndex { result += run(String(text[cursor...]), rightToLeft: true) }
        return result
    }

    // MARK: Fixed parts

    private static func xml(_ body: String) -> String { "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n" + body }
    private static let contentTypes = xml("""
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
    <Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
    <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>\
    <Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/></Types>
    """)
    private static let relations = xml("""
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" \
    Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
    """)
    private static let documentRelations = xml("""
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" \
    Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rId2" \
    Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/></Relationships>
    """)
    private static let styles: String = {
        func style(_ id: String, _ name: String, _ size: Int, bold: Bool, before: Int, extra: String = "") -> String {
            "<w:style w:type=\"paragraph\" w:styleId=\"\(id)\"><w:name w:val=\"\(name)\"/><w:basedOn w:val=\"Normal\"/><w:qFormat/><w:pPr><w:keepNext/><w:spacing w:before=\"\(before)\" w:after=\"80\"/>\(extra)</w:pPr><w:rPr>\(bold ? "<w:b/><w:bCs/>" : "")<w:sz w:val=\"\(size)\"/><w:szCs w:val=\"\(size)\"/></w:rPr></w:style>"
        }
        return xml("""
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:docDefaults><w:rPrDefault><w:rPr>\
        <w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/><w:sz w:val="22"/><w:szCs w:val="22"/><w:lang w:val="en-US" w:bidi="he-IL"/></w:rPr></w:rPrDefault></w:docDefaults>\
        <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/><w:pPr><w:spacing w:after="80" w:line="276" w:lineRule="auto"/></w:pPr></w:style>\
        \(style("Title", "Title", 36, bold: true, before: 0))\(style("Subtitle", "Subtitle", 20, bold: false, before: 0))\
        \(style("Heading1", "heading 1", 28, bold: true, before: 280, extra: "<w:outlineLvl w:val=\"0\"/>"))\(style("Heading2", "heading 2", 24, bold: true, before: 200, extra: "<w:outlineLvl w:val=\"1\"/>"))\
        <w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:qFormat/></w:style></w:styles>
        """)
    }()
    private static let numbering = xml("""
    <w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="hybridMultilevel"/>\
    <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="•"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="567" w:hanging="283"/></w:pPr>\
    <w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/></w:rPr></w:lvl></w:abstractNum><w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num></w:numbering>
    """)
}

/// Uncompressed ZIP, which every office program reads.
enum ZipArchive {
    private static let table: [UInt32] = (0..<256).map { index in (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 } }
    static func checksum(_ data: Data) -> UInt32 { ~data.reduce(~0) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) } }

    static func make(_ files: [(name: String, data: Data)]) -> Data {
        var archive = Data(), directory = Data()
        func put16(_ value: Int, _ out: inout Data) { withUnsafeBytes(of: UInt16(value).littleEndian) { out.append(contentsOf: $0) } }
        func put32(_ value: UInt32, _ out: inout Data) { withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) } }
        for file in files {
            let name = Data(file.name.utf8), offset = UInt32(archive.count), size = UInt32(file.data.count)
            func common(_ out: inout Data) {
                put16(20, &out); put16(0x0800, &out); put16(0, &out); put16(0, &out); put16(0x5C21, &out) // version, UTF-8 names, stored, fixed time and date
                put32(checksum(file.data), &out); put32(size, &out); put32(size, &out); put16(name.count, &out); put16(0, &out)
            }
            put32(0x0403_4B50, &archive); common(&archive); archive.append(name); archive.append(file.data)
            put32(0x0201_4B50, &directory); put16(20, &directory); common(&directory)
            put16(0, &directory); put16(0, &directory); put16(0, &directory); put32(0, &directory); put32(offset, &directory); directory.append(name)
        }
        let start = UInt32(archive.count)
        archive.append(directory)
        put32(0x0605_4B50, &archive); put16(0, &archive); put16(0, &archive); put16(files.count, &archive); put16(files.count, &archive)
        put32(UInt32(directory.count), &archive); put32(start, &archive); put16(0, &archive)
        return archive
    }
}
