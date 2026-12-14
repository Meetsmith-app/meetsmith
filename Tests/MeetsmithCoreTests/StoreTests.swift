import Foundation
import Testing
@testable import MeetsmithCore

@Suite struct StoreTests {
    private func bytes(_ store: Store) throws -> Data {
        try ["meetsmith.sqlite", "meetsmith.sqlite-wal"].reduce(into: Data()) { data, name in
            let file = store.home.appending(path: name)
            if FileManager.default.fileExists(atPath: file.path) { data += try Data(contentsOf: file) }
        }
    }

    @Test func storage_migrationsAreVersionedAndReopen() throws {
        let store = try freshStore()
        #expect(store.db.userVersion == Migrations.all.count)
        let note = try makeNote(store, "נשמר")
        store.db.close()
        #expect(try Store(home: store.home).note(note.id)?.title == "נשמר")
        let newer = try Store(home: store.home)
        try newer.db.execute("PRAGMA user_version=99")
        newer.db.close()
        #expect(throws: DatabaseError.self) { try Store(home: store.home) }
    }

    @Test func storage_failedTransactionLeavesNothing() throws {
        let store = try freshStore()
        #expect(throws: LLMError.self) { try store.db.transaction { try store.setSetting("a", "1"); throw LLMError.offline } }
        #expect(try store.setting("a") == nil)
    }

    @Test func f21_noteTextSurvivesAbruptEnd() throws {
        let store = try freshStore()
        var note = try makeNote(store, "כתיבה")
        note.personalNote = "# חשוב\n- [ ] לשאול על מחיר\nhttps://example.com"
        try store.save(note)
        // A second connection sees the text although the first was never closed, as after a force quit.
        #expect(try Store(home: store.home, readOnly: true).note(note.id)?.personalNote == note.personalNote)
    }

    @Test func f29_afterThirtyOneDaysTranscriptIsGone() throws {
        let store = try freshStore(), secret = "אבטיחסגולנדיר"
        let old = try makeNote(store, "ישנה", lines: [(.others, "דיברנו על \(secret) היום")])
        let written = try summary(store, old, line: "סוכם להמשיך")
        var kept = try makeNote(store, "שמורה", lines: [(.me, "\(secret) נשאר")])
        kept.keepForever = true; try store.save(kept, now: base)
        let recent = try makeNote(store, "חדשה", at: base.addingTimeInterval(20 * day), lines: [(.me, "טקסט חדש")])
        #expect(try store.sources(summaryID: written.id, lineID: written.sections[0].lines[0].id).count == 1)

        #expect(try store.applyRetention(.month, activatedAt: base, now: base.addingTimeInterval(31 * day)) == 1)
        #expect(try store.segments(noteID: old.id).isEmpty)
        #expect(try store.note(old.id)?.transcriptDeletedAt != nil)
        #expect(try store.summaries(noteID: old.id)[0].plainText == written.plainText)
        #expect(try store.summaries(noteID: old.id)[0].allLines.allSatisfy { $0.sources.isEmpty })
        #expect(try store.sources(summaryID: written.id, lineID: written.sections[0].lines[0].id).isEmpty)
        #expect(try store.segments(noteID: recent.id).count == 1)
        #expect(try store.search(secret).map(\.noteID) == [kept.id])
        kept.keepForever = false; try store.save(kept, now: base)
        try store.deleteTranscript(noteID: kept.id)
        #expect(try bytes(store).range(of: Data(secret.utf8)) == nil)
    }

    @Test func f29_graceWeekAndOffAndBusy() throws {
        let store = try freshStore()
        let note = try makeNote(store, "א", lines: [(.me, "שלום")])
        let later = base.addingTimeInterval(60 * day)
        #expect(try store.applyRetention(.off, activatedAt: base, now: later) == 0)
        #expect(try store.applyRetention(.day, activatedAt: later.addingTimeInterval(-6 * day), now: later) == 0)
        #expect(try store.applyRetention(.day, activatedAt: base, now: later, busyNoteIDs: [note.id]) == 0)
        #expect(try store.applyRetention(.day, activatedAt: base, now: later) == 1)
        var settings = AppSettings()
        #expect(settings.retention == .month)
        settings.setRetention(.month, now: base); settings.setRetention(.week, now: later)
        #expect(settings.retentionActivatedAt == base)
        settings.setRetention(.off, now: later); settings.setRetention(.day, now: later)
        #expect(settings.retentionActivatedAt == later)
    }

    @Test func f29_deleteSegmentAndWords() throws {
        let store = try freshStore(), note = try makeNote(store, "א", lines: [(.me, "המספר הוא חמישים ושתיים אלף"), (.others, "למחוק אותי")])
        let parts = try store.segments(noteID: note.id)
        try store.deleteWords("חמישים ושתיים", inSegment: parts[0].id)
        try store.deleteSegment(parts[1].id)
        #expect(try store.segments(noteID: note.id).map(\.text) == ["המספר הוא אלף"])
        #expect(try store.search("חמישים").isEmpty && store.search("למחוק").isEmpty)
        #expect(try bytes(store).range(of: Data("חמישים".utf8)) == nil)
    }

    @Test func f30_seriesRuleAndOneTimeRemoval() throws {
        let store = try freshStore(), folder = Folder(name: "שבועית")
        try store.save(folder)
        let first = try makeNote(store, "1", event: event("e1", at: base, series: "s"))
        try store.save(FolderRule(folderID: folder.id, kind: .series, value: "s"))
        #expect(try store.notes(inFolder: folder.id).map(\.id) == [first.id])
        try store.removeNote(first.id, fromFolder: folder.id)
        try store.save(first)
        #expect(try store.notes(inFolder: folder.id).isEmpty)
        let second = try makeNote(store, "2", at: base.addingTimeInterval(7 * day), event: event("e2", at: base.addingTimeInterval(7 * day), series: "s"))
        #expect(try store.notes(inFolder: folder.id).map(\.id) == [second.id])
        #expect(try store.rules(folderID: folder.id).count == 1)
        let other = Folder(name: "עוד", parentID: folder.id); try store.save(other)
        try store.addNote(first.id, toFolder: other.id)
        #expect(try store.notes(inFolder: folder.id).count == 2) // a folder shows its subfolders too
        var loop = folder; loop.parentID = other.id
        #expect(throws: DatabaseError.self) { try store.save(loop) }
        #expect(try store.people(inFolder: folder.id).first?.email == "dana@client.com")
    }

    @Test func f31_hebrewPrefixes() throws {
        let store = try freshStore()
        let note = try makeNote(store, "תכנון", lines: [(.others, "מה שחסר בתקציב ושבמחלקה לא ראו, ודו״ח השנה")])
        for query in ["תקציב", "מחלקה", "דוח", "דו\"ח", "תקצ", "חסר תקציב"] { #expect(try store.search(query).map(\.noteID) == [note.id], "\(query)") }
        #expect(try store.search("ארנק").isEmpty)
        #expect(try store.search("\" OR * (").isEmpty)
    }

    @Test func f31_filtersAndTrash() throws {
        let store = try freshStore()
        let a = try makeNote(store, "תקציב א", event: event("1", at: base)), b = try makeNote(store, "תקציב ב", at: base.addingTimeInterval(10 * day), event: event("2", at: base, guests: [guest("יואב", "yoav@other.io")]))
        #expect(try store.search("תקציב", filter: SearchFilter(person: "yoav@other.io")).map(\.noteID) == [b.id])
        #expect(try store.search("תקציב", filter: SearchFilter(company: "client.com")).map(\.noteID) == [a.id])
        #expect(try store.search("תקציב", filter: SearchFilter(from: base.addingTimeInterval(day))).map(\.noteID) == [b.id])
        #expect(try store.search("יואב").map(\.noteID) == [b.id])
        try store.moveToTrash(b.id)
        #expect(try store.search("תקציב").map(\.noteID) == [a.id])
    }

    @Test func f31_thousandNotesUnder200ms() throws {
        let store = try freshStore(), words = "לקוח מחיר תאריך גרסה בדיקה צוות יעד מסמך חוזה תקציב אישור ספק".split(separator: " ").map(String.init)
        try store.db.transaction { for index in 0..<1000 {
            let note = Note(title: "פגישה \(index)", started: base.addingTimeInterval(Double(index) * 60))
            try store.save(note, now: base)
            let lines = (0..<20).map { (line: Int) -> Segment in
                let picked: [String] = (0..<15).map { (offset: Int) -> String in words[(index * 7 + line * 3 + offset) % words.count] }
                let tail = index == 777 ? " אבוקדו" : ""
                return Segment(noteID: note.id, channel: .others, start: Double(line), end: Double(line) + 1, text: picked.joined(separator: " ") + tail)
            }
            try store.add(lines)
        } }
        _ = try store.search("מחיר")
        let clock = ContinuousClock()
        for query in ["אבוקדו", "תקציב", "תקציב ספק"] {
            var hits: [SearchHit] = []
            let time = try clock.measure { hits = try store.search(query) }
            #expect(!hits.isEmpty)
            #expect(time < .milliseconds(200), "\(query): \(time)")
        }
        #expect(try store.search("אבוקדו").count == 1)
    }

    @Test func f32_peopleAndCompanies() throws {
        let store = try freshStore()
        let a = try makeNote(store, "א", event: event("1", at: base)), b = try makeNote(store, "ב", at: base.addingTimeInterval(day), event: event("2", at: base, guests: [guest("דנה", "DANA@client.com"), guest("רון", "ron@ours.co.il"), guest("גל", "gal@gmail.com")]))
        try makeNote(store, "ג")
        #expect(Set(try store.notes(withPerson: "dana@client.com").map(\.id)) == [a.id, b.id])
        #expect(try store.notes(withPerson: "ron@ours.co.il").map(\.id) == [b.id])
        #expect(try store.companies().map(\.domain) == ["client.com"])
        #expect(try store.companies()[0].name == "Client")
        #expect(try store.people().first { $0.email == "dana@client.com" }?.noteCount == 2)
    }

    @Test func f46_trashRestoreAndPurge() throws {
        let store = try freshStore(), folder = Folder(name: "ת"), note = try makeNote(store, "למחיקה", lines: [(.me, "טקסט")])
        try store.save(folder); try store.addNote(note.id, toFolder: folder.id)
        try store.moveToTrash(note.id, now: base)
        #expect(try store.notes().isEmpty && store.trash().count == 1)
        #expect(try store.purgeTrash(now: base.addingTimeInterval(29 * day)) == 0)
        try store.restore(note.id)
        #expect(try store.folders(ofNote: note.id) == [folder.id])
        try store.moveToTrash(note.id, now: base)
        try store.deleteFolder(folder.id)
        try store.restore(note.id)
        #expect(try store.note(note.id)?.deletedAt == nil && store.folders(ofNote: note.id).isEmpty)
        try store.moveToTrash(note.id, now: base)
        #expect(try store.purgeTrash(now: base.addingTimeInterval(31 * day)) == 1)
        #expect(try store.note(note.id) == nil && store.segments(noteID: note.id).isEmpty)
        #expect(try store.db.query("SELECT COUNT(*) FROM fts", []) { $0.int(0) } == [0])
    }

    @Test func f48_tasksLinkAndPersist() throws {
        let store = try freshStore(), note = try makeNote(store, "א", lines: [(.me, "אשלח הצעה")])
        let written = try summary(store, note, line: "ש", action: "לשלוח הצעה", owner: "אני")
        try store.importTasks(from: written); try store.importTasks(from: written)
        var tasks = try store.tasks()
        #expect(tasks.count == 1 && tasks[0].noteID == note.id && tasks[0].owner == "אני")
        tasks[0].done = true; try store.save(tasks[0])
        try store.save(TaskItem(text: "ידנית", created: base))
        store.db.close()
        let again = try Store(home: store.home).tasks()
        #expect(again.count == 2 && again.first { $0.text == "לשלוח הצעה" }?.done == true)
    }

    @Test func f36_settingsPersistAndTolerateOldFiles() throws {
        let store = try freshStore()
        var settings = AppSettings()
        settings.mutedBundleIDs = ["us.zoom.xos"]; settings.autoStart = true; settings.retention = .year; settings.profile.name = "נועם"; settings.markdownFolder = "/tmp/x"
        settings.dictationStyles = ["com.apple.mail": .plain]; settings.excludedCalendarIDs = ["c"]
        try store.save(settings)
        store.db.close()
        let again = try Store(home: store.home)
        #expect(again.loadSettings() == settings)
        try again.setSetting("app", #"{"autoStart":true,"retention":"unknown","future":1}"#)
        #expect(again.loadSettings().autoStart && again.loadSettings().retention == .month)
    }

    @Test func f50_eraseLeavesNothing() throws {
        let store = try freshStore(), note = try makeNote(store, "א")
        try store.addImage(noteID: note.id, at: base, data: Data([1]))
        try store.eraseEverything()
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.home.path).isEmpty)
    }

    @Test func f41_vocabularyLimits() throws {
        let store = try freshStore()
        try store.save(Store.VocabularyEntry(term: "סמית")); try store.save(Store.VocabularyEntry(term: "החתימה שלי", replacement: "בברכה, נועם"))
        #expect(throws: DatabaseError.self) { try store.save(Store.VocabularyEntry(term: "ארוך", replacement: String(repeating: "א", count: 2001))) }
        #expect(try store.vocabulary().count == 2)
    }

    @Test func f45_termInThreeMeetingsAndRemoval() throws {
        let store = try freshStore()
        for (index, text) in ["דנו על פרויקט נחשון", "חוזרים לנחשון", "העיכוב בנחשון ובפרגולה"].enumerated() { try makeNote(store, "א", at: base.addingTimeInterval(Double(index) * day), event: event("\(index)", at: base), lines: [(.me, text)]) }
        var context = try ContextBuilder.build(store: store, now: base.addingTimeInterval(3 * day))
        #expect(context.terms.contains { $0.text == "נחשון" && $0.notes == 3 })
        #expect(!context.terms.contains { $0.text.contains("פרגולה") })
        #expect(context.contacts.first?.notes == 3 && context.noteCount == 3 && context.activity.map(\.notes).reduce(0, +) == 3)
        try store.hideTerm("נחשון")
        context = try ContextBuilder.build(store: store, now: base.addingTimeInterval(3 * day))
        #expect(!context.terms.contains { $0.text == "נחשון" })
    }

    @Test func f30_folderIsSuggestedAfterAMeeting() throws {
        let store = try freshStore(), client = Folder(name: "לקוח"), other = Folder(name: "אחר")
        try store.save(client); try store.save(other)
        let old = Note(started: base, event: event("1", at: base)), far = Note(started: base, event: event("2", at: base, guests: [guest("רון", "ron@else.com")]))
        let new = Note(started: base, event: event("3", at: base)), stranger = Note(started: base, event: event("4", at: base, guests: [guest("גיל", "gil@nowhere.com")]))
        for note in [old, far, new, stranger] { try store.save(note) }
        try store.addNote(old.id, toFolder: client.id); try store.addNote(far.id, toFolder: other.id)
        #expect(try store.suggestedFolder(noteID: new.id)?.id == client.id)
        #expect(try store.suggestedFolder(noteID: stranger.id) == nil)
        try store.dismissFolderSuggestion(noteID: new.id)
        #expect(try store.suggestedFolder(noteID: new.id) == nil)
        #expect(try store.suggestedFolder(noteID: old.id) == nil) // already filed
    }
}
