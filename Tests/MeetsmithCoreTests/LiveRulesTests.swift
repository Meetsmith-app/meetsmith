import CoreGraphics
import Foundation
import Testing
@testable import MeetsmithCore

@Suite struct LiveRulesTests {
    private func slide(_ shade: CGFloat, box: CGFloat) throws -> [UInt8] {
        let context = try #require(CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: shade, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
        context.setFillColor(gray: 1 - shade, alpha: 1); context.fill(CGRect(x: box, y: 80, width: 200, height: 150))
        let image = try #require(context.makeImage())
        return try #require(ImageFingerprint.make(image))
    }

    @Test func f34_slideForTenSecondsIsKeptOnce() throws {
        var keeper = SlideKeeper()
        let a = try slide(1, box: 40), b = try slide(1, box: 380)
        #expect([a, a, a, b, b, a, a].map { keeper.shouldKeep($0) } == [false, true, false, false, true, false, false])
        var quick = SlideKeeper()
        #expect([a, b, a, b].allSatisfy { !quick.shouldKeep($0) }) // moving video is not a slide
        #expect(MeetingWindowCamera.interval * 2 < 10)
    }

    @Test func f34_onlyTheMeetingWindow() {
        func allowed(_ title: String, _ id: String) -> Bool { ShotPolicy.allowed(windowTitle: title, windowBundleID: id, meetingBundleID: "us.zoom.xos", meetingTitle: "Zoom Meeting") }
        #expect(allowed("Zoom Meeting", "us.zoom.xos") && !allowed("Zoom Meeting", "com.apple.Safari") && !allowed("Settings", "us.zoom.xos") && !allowed("", "us.zoom.xos"))
    }

    @Test func f41_phrasesStyleAndWakeWord() {
        let words = [Store.VocabularyEntry(term: "החתימה שלי", replacement: "בברכה, נועם $1"), Store.VocabularyEntry(term: "סמית")]
        func run(_ text: String, _ style: DictationStyle = .asSpoken) -> DictationText.Result { DictationText.prepare(text, vocabulary: words, style: style, wakeWord: "סמית") }
        #expect(run("תודה רבה. החתימה שלי") == .insert("תודה רבה. בברכה, נועם $1"))
        #expect(run("בהחתימה שליו") == .insert("בהחתימה שליו"))
        #expect(run("שלום, מה שלומך? זה 12.5.", .plain) == .insert("שלום מה שלומך זה 12.5"))
        #expect(run("נתראה מחר.", .noFinalPeriod) == .insert("נתראה מחר"))
        #expect(run("סמית, נסח תשובה מנומסת") == .command("נסח תשובה מנומסת"))
        #expect(run("סמיתים רבים") == .insert("סמיתים רבים"))
    }

    @Test func f41_dictationIsNotAMeeting() async throws {
        let store = try freshStore(), mic = FakeCapture(.me), dictation = DictationSession(capture: mic, engine: ScriptedSpeech(["שלום", "עולם"]))
        try await dictation.start(locale: "he_IL", hints: [], partial: { _ in })
        mic.play(wordAudio(0)); mic.play(wordAudio(1))
        #expect(await dictation.finish() == "שלום עולם")
        #expect(try store.notes().isEmpty && AudioSpool.leftovers(in: store.spoolFolder).isEmpty)
    }
}
