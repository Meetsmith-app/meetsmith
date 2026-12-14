import MeetsmithCore
import SwiftUI

struct TranscriptPane: View {
    @Environment(AppModel.self) private var model
    let note: Note
    let segments: [Segment]
    let live: LiveRecording?
    @Binding var query: String
    @State private var renaming: Segment?
    @State private var cutting: Segment?
    @State private var text = ""
    @State private var follow = true

    private var visible: [Segment] {
        guard !query.isEmpty else { return segments }
        let wanted = HebrewText.normalize(query)
        return segments.filter { HebrewText.normalize($0.text).contains(wanted) }
    }

    var body: some View {
        if segments.isEmpty, live == nil { empty } else {
            VStack(spacing: 0) {
                HStack {
                    TextField(tr("Search the transcript", "חיפוש בתמלול"), text: $query).field().frame(maxWidth: 260)
                    Spacer()
                    if !query.isEmpty { Text(tr("\(visible.count) segments", "\(visible.count) קטעים")).font(Theme.small).foregroundStyle(Theme.muted) }
                }.padding(.horizontal, 24).padding(.vertical, 8)
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(visible.enumerated()), id: \.element.id) { index, segment in
                                if query.isEmpty, index > 0, segment.start - visible[index - 1].end > 120 { gap(segment.start - visible[index - 1].end) }
                                Bubble(segment: segment, showsName: index == 0 || visible[index - 1].speakerLabel != segment.speakerLabel).id(segment.id).contextMenu { menu(segment) }
                            }
                            if query.isEmpty { ForEach(Channel.allCases, id: \.self) { channel in if let words = live?.partial[channel], !words.isEmpty { Bubble(segment: Segment(id: "partial-\(channel.rawValue)", noteID: note.id, channel: channel, start: 0, end: 0, text: words), showsName: false).opacity(0.7) } } }
                            Color.clear.frame(height: 1).id("end").onAppear { follow = true }.onDisappear { follow = false }
                        }.padding(.horizontal, 24).padding(.bottom, 16).frame(maxWidth: 820).frame(maxWidth: .infinity)
                    }
                    .onChange(of: segments.count) { if live != nil, follow { reader.scrollTo("end") } }
                }
            }
            .alert(tr("Speaker name", "שם הדובר"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField(tr("Name", "שם"), text: $text)
                Button(tr("Save", "שמירה")) { if let item = renaming { model.change { try model.store.renameSpeaker(noteID: note.id, channel: item.channel, from: item.speaker, to: text) } } }
                Button(tr("Cancel", "ביטול"), role: .cancel) {}
            } message: { Text(tr("The name will be updated throughout this transcript.", "השם יתעדכן בכל התמלול הזה.")) }
            .alert(tr("Delete words", "מחיקת מילים"), isPresented: Binding(get: { cutting != nil }, set: { if !$0 { cutting = nil } })) {
                TextField(tr("Words to delete", "המילים למחיקה"), text: $text)
                Button(tr("Delete", "מחיקה"), role: .destructive) { if let item = cutting { model.change { try model.store.deleteWords(text, inSegment: item.id) } } }
                Button(tr("Cancel", "ביטול"), role: .cancel) {}
            } message: { Text(tr("The words will be removed from the transcript and from search, and can't be restored.", "המילים יימחקו מהתמלול ומהחיפוש, ואי אפשר לשחזר אותן.")) }
        }
    }

    @ViewBuilder private var empty: some View {
        if let date = note.transcriptDeletedAt { StateMessage(symbol: "trash", title: tr("The transcript was deleted", "התמלול נמחק"), text: tr("It was deleted on \(Clock.shortDate(date)) by your retention setting or at your request. The summary and your note stayed.", "הוא נמחק ב-\(Clock.shortDate(date)) לפי הגדרת השמירה או לבקשתך. הסיכום והפתק שלך נשארו."), button: tr("Retention settings", "הגדרות שמירה")) { model.screen = .settings } }
        else { StateMessage(symbol: "text.bubble", title: tr("No transcript", "אין תמלול"), text: tr("The transcript shows up here as people speak.", "התמלול מופיע כאן תוך כדי דיבור.")) }
    }
    private func gap(_ seconds: Double) -> some View {
        Text(tr("\(max(1, Int(seconds / 60))) min pause", "הפסקה של \(max(1, Int(seconds / 60))) דק׳")).font(Theme.small).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
    }
    @ViewBuilder private func menu(_ segment: Segment) -> some View {
        Button(tr("Copy", "העתקה")) { model.copyText(segment.text, message: tr("Segment copied", "הקטע הועתק")) }
        Button(tr("Rename speaker", "שינוי שם הדובר")) { text = segment.speaker ?? ""; renaming = segment }
        Button(tr("Delete words from the segment", "מחיקת מילים מהקטע")) { text = ""; cutting = segment }
        Button(tr("Delete segment", "מחיקת הקטע"), role: .destructive) { model.change { try model.store.deleteSegment(segment.id) } }
    }
}

/// Own words sit on the right with a warm edge, everyone else's on the left.
struct Bubble: View {
    let segment: Segment
    let showsName: Bool
    private var mine: Bool { segment.channel == .me }
    var body: some View {
        HStack {
            if !mine { Spacer(minLength: 48) }
            VStack(alignment: .leading, spacing: 4) {
                if showsName { HStack(spacing: 6) { Text(segment.speakerLabel).font(.system(size: 12, weight: .semibold)).foregroundStyle(mine ? Theme.mine : Theme.accent); Text(Clock.offset(segment.start)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.muted) } }
                Text(segment.text).font(Theme.body).foregroundStyle(Theme.ink).lineSpacing(3).textSelection(.enabled).environment(\.layoutDirection, HebrewText.direction(segment.text) == .ltr ? .leftToRight : .rightToLeft)
            }.padding(.horizontal, 13).padding(.vertical, 9).background(mine ? Theme.surface : Theme.raised, in: .rect(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
            if mine { Spacer(minLength: 48) }
        }.accessibilityElement(children: .combine)
    }
}
