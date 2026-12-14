import AppKit
import MeetsmithCore
import SwiftUI

/// Plain text with light Markdown: headings, lists, tasks and links are drawn while typing, and every paragraph finds its own direction.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    var placeholder = ""

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = EditorView(frame: .zero)
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 4, height: 8)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.baseWritingDirection = L10n.isHebrew ? .rightToLeft : .leftToRight
        view.placeholder = placeholder
        view.string = text
        view.setAccessibilityLabel(tr("My note", "הפתק שלי"))
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = view
        context.coordinator.style(view)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? EditorView, view.string != text, !view.hasMarkedText() else { return }
        view.string = text
        context.coordinator.style(view)
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditor
        init(_ parent: MarkdownEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? EditorView, !view.hasMarkedText() else { return }
            style(view)
            parent.text = view.string
        }

        func style(_ view: NSTextView) {
            guard let storage = view.textStorage else { return }
            let whole = storage.string as NSString
            storage.beginEditing()
            whole.enumerateSubstrings(in: NSRange(location: 0, length: whole.length), options: [.byParagraphs]) { line, range, full, _ in
                let line = line ?? ""
                let paragraph = NSMutableParagraphStyle()
                paragraph.baseWritingDirection = HebrewText.direction(line) == .rtl ? .rightToLeft : .leftToRight
                paragraph.alignment = .natural
                paragraph.lineSpacing = 4
                var font = NSFont.systemFont(ofSize: 15), color = NSColor(Theme.ink)
                let level = line.prefix { $0 == "#" }.count
                if (1...3).contains(level), line.dropFirst(level).first == " " { font = .boldSystemFont(ofSize: CGFloat(23 - level * 2)); paragraph.paragraphSpacingBefore = 8 }
                if line.hasPrefix("- ") || line.hasPrefix("* ") { paragraph.headIndent = 14 }
                let done = line.hasPrefix("- [x] ")
                if done { color = NSColor(Theme.muted) }
                storage.setAttributes([.font: font, .foregroundColor: color, .paragraphStyle: paragraph, .strikethroughStyle: done ? NSUnderlineStyle.single.rawValue : 0], range: full)
                if let marker = ["- [ ] ", "- [x] ", "- ", "* ", "### ", "## ", "# "].first(where: line.hasPrefix) { storage.addAttributes([.foregroundColor: NSColor(Theme.muted), .strikethroughStyle: 0], range: NSRange(location: range.location, length: (marker as NSString).length)) }
                for url in MeetingLinkExtractor.urls(in: line) {
                    let place = (line as NSString).range(of: url.absoluteString)
                    if place.location != NSNotFound { storage.addAttributes([.link: url, .foregroundColor: NSColor(Theme.accent)], range: NSRange(location: range.location + place.location, length: place.length)) }
                }
            }
            storage.endEditing()
            view.typingAttributes[.font] = NSFont.systemFont(ofSize: 15)
            view.needsDisplay = true
        }

        /// Return continues a list; return on an empty item ends it.
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let whole = view.string as NSString, range = whole.lineRange(for: NSRange(location: view.selectedRange().location, length: 0))
            let line = whole.substring(with: range).trimmingCharacters(in: .newlines)
            guard let marker = ["- [ ] ", "- [x] ", "- ", "* "].first(where: line.hasPrefix) else { return false }
            if line.count == marker.count { view.insertText("", replacementRange: NSRange(location: range.location, length: (line as NSString).length)) } else {
                view.insertText("\n" + (marker == "- [x] " ? "- [ ] " : marker), replacementRange: view.selectedRange())
            }
            return true
        }
    }
}

final class EditorView: NSTextView {
    var placeholder = ""

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = L10n.isHebrew ? .rightToLeft : .leftToRight
        (placeholder as NSString).draw(in: bounds.insetBy(dx: 9, dy: 8), withAttributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor(Theme.muted), .paragraphStyle: style])
    }

    /// Puts or removes a marker at the start of the current line.
    func toggle(_ marker: String) {
        let whole = string as NSString, range = whole.lineRange(for: NSRange(location: selectedRange().location, length: 0))
        let line = whole.substring(with: range)
        let known = ["- [ ] ", "- [x] ", "- ", "# ", "## "].first(where: line.hasPrefix) ?? ""
        insertText(known == marker ? "" : marker, replacementRange: NSRange(location: range.location, length: (known as NSString).length))
    }

    /// A click on the box of a task marks it.
    override func mouseDown(with event: NSEvent) {
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)), whole = string as NSString
        if whole.length > 0 {
            let range = whole.lineRange(for: NSRange(location: min(index, whole.length - 1), length: 0)), line = whole.substring(with: range)
            if index - range.location <= 4, line.hasPrefix("- [ ]") || line.hasPrefix("- [x]") {
                insertText(line.hasPrefix("- [ ]") ? "x" : " ", replacementRange: NSRange(location: range.location + 3, length: 1))
                return
            }
        }
        super.mouseDown(with: event)
    }
}

/// Buttons above the editor act on whichever editor has the cursor.
struct EditorTools: View {
    private func apply(_ marker: String) { (NSApp.keyWindow?.firstResponder as? EditorView)?.toggle(marker) }
    var body: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "textformat.size", label: tr("Heading", "כותרת")) { apply("# ") }
            IconButton(symbol: "list.bullet", label: tr("List", "רשימה")) { apply("- ") }
            IconButton(symbol: "checklist", label: tr("Task", "משימה")) { apply("- [ ] ") }
        }
    }
}
