import AppKit
import ApplicationServices
import Foundation

public enum DictationText {
    public enum Result: Sendable, Equatable { case insert(String), command(String) }

    /// Applies saved phrases and style. Words themselves never change, except a saved phrase the user defined.
    public static func prepare(_ text: String, vocabulary: [Store.VocabularyEntry], style: DictationStyle, wakeWord: String) -> Result {
        let spoken = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let wake = wakeWord.trimmingCharacters(in: .whitespaces)
        if !wake.isEmpty, spoken.hasPrefix(wake) {
            let rest = spoken.dropFirst(wake.count)
            if let next = rest.first, !next.isLetter { return .command(rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?"))) }
        }
        var out = spoken
        for entry in vocabulary.sorted(by: { $0.term.count > $1.term.count }) {
            guard let replacement = entry.replacement, let expression = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])\(NSRegularExpression.escapedPattern(for: entry.term))(?![\\p{L}\\p{N}])", options: .caseInsensitive) else { continue }
            out = expression.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
        }
        switch style {
        case .asSpoken: break
        case .noFinalPeriod: if out.hasSuffix(".") { out.removeLast() }
        case .plain: out = String(out.enumerated().filter { !".,;:!?".contains($0.element) || isInsideToken(out, $0.offset) }.map(\.element))
        }
        return .insert(out)
    }
    /// "12.5" and "a.com" keep their marks.
    private static func isInsideToken(_ text: String, _ offset: Int) -> Bool {
        let characters = Array(text)
        return offset > 0 && offset + 1 < characters.count && !characters[offset - 1].isWhitespace && !characters[offset + 1].isWhitespace
    }

    public static func answer(command: String, engine: any LLMEngine, model: String) async throws -> String {
        try await engine.complete(LLMRequest(system: tr("The user dictated a short request to you. Return only the text to type at the cursor, without an introduction and without formatting marks.", "המשתמש הכתיב לך בקשה קצרה. החזר רק את הטקסט שצריך להקליד במקום הסמן, בלי הקדמה ובלי סימני עיצוב."), prompt: command, model: model, maxTokens: 2000)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Puts text where the cursor is, in whichever app has the focus.
@MainActor public enum TextInserter {
    public enum Outcome: Sendable { case inserted, copied }

    /// Without Accessibility permission the text waits in the clipboard and the caller says so.
    public static func insert(_ text: String) -> Outcome {
        guard AXIsProcessTrusted() else { copy(text); return .copied }
        let system = AXUIElementCreateSystemWide()
        if let value = AXWindowReader.copy(system, kAXFocusedUIElementAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() {
            let field = value as! AXUIElement // type checked on the line above
            let before = AXWindowReader.copy(field, kAXValueAttribute) as? String
            if AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFTypeRef) == .success,
               let after = AXWindowReader.copy(field, kAXValueAttribute) as? String, after != before { return .inserted }
        }
        paste(text)
        return .inserted
    }

    private static func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }

    /// For apps that ignore Accessibility edits. The old clipboard text comes back afterwards.
    private static func paste(_ text: String) {
        let old = NSPasteboard.general.string(forType: .string)
        copy(text)
        let mine = NSPasteboard.general.changeCount
        for down in [true, false] {
            let key = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: down)
            key?.flags = .maskCommand
            key?.post(tap: .cghidEventTap)
        }
        Task { try? await Task.sleep(for: .milliseconds(600)); if NSPasteboard.general.changeCount == mine, let old { copy(old) } }
    }
}

/// One spoken passage. It is never stored as a meeting and leaves no file.
public actor DictationSession {
    private let capture: any ChannelCapture
    private let engine: any SpeechEngine
    private var session: (any SpeechSession)?
    private var reader: Task<String, Never>?
    public init(capture: any ChannelCapture, engine: any SpeechEngine) { self.capture = capture; self.engine = engine }

    public func start(locale: String, hints: [String], partial: @escaping @Sendable (String) -> Void) async throws {
        let session = try await engine.makeSession(locale: locale, hints: hints)
        self.session = session
        reader = Task {
            var done: [String] = []
            do { for try await result in session.results { if result.isFinal { done.append(result.text); partial(done.joined(separator: " ")) } else { partial((done + [result.text]).joined(separator: " ")) } } } catch {}
            return done.joined(separator: " ")
        }
        do { try await capture.open(deliver: { session.feed($0) }, interrupted: {}) } catch { await session.cancel(); self.session = nil; throw error }
    }

    public func finish() async -> String {
        await capture.close()
        try? await session?.finish()
        session = nil
        return await reader?.value ?? ""
    }
    public func cancel() async { await capture.close(); await session?.cancel(); session = nil; _ = await reader?.value }
}
