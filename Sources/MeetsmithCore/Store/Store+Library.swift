import Foundation

extension Store {
    // MARK: Folders

    public func folders() throws -> [Folder] {
        try db.query("SELECT id,name,symbol,details,parent_id,favorite FROM folder ORDER BY favorite DESC, name", []) {
            Folder(id: $0.string(0), name: $0.string(1), symbol: $0.string(2), details: $0.string(3), parentID: $0.optString(4), favorite: $0.bool(5))
        }
    }
    public func save(_ folder: Folder) throws {
        var parent = folder.parentID
        let all = try folders()
        var seen: Set<String> = [folder.id]
        while let current = parent {           // a folder may not become its own ancestor
            guard seen.insert(current).inserted else { throw DatabaseError(code: 1, message: tr("A folder can't be inside itself", "תיקייה לא יכולה להיות בתוך עצמה")) }
            parent = all.first { $0.id == current }?.parentID
        }
        try db.run("""
        INSERT INTO folder VALUES(?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,symbol=excluded.symbol,details=excluded.details,parent_id=excluded.parent_id,favorite=excluded.favorite
        """, folder.id, folder.name, folder.symbol, folder.details, folder.parentID, folder.favorite)
    }
    public func deleteFolder(_ id: String) throws { try db.run("DELETE FROM folder WHERE id=?", id) }
    public func folders(ofNote id: String) throws -> [String] { try db.query("SELECT folder_id FROM folder_note WHERE note_id=?", id) { $0.string(0) } }

    public func addNote(_ noteID: String, toFolder folderID: String) throws {
        try db.transaction {
            try db.run("INSERT OR IGNORE INTO folder_note VALUES(?,?)", folderID, noteID)
            try db.run("DELETE FROM folder_exclusion WHERE folder_id=? AND note_id=?", folderID, noteID)
        }
    }
    /// A one-time removal: the rule keeps working for the next meetings but will not bring this note back.
    public func removeNote(_ noteID: String, fromFolder folderID: String) throws {
        try db.transaction {
            try db.run("DELETE FROM folder_note WHERE folder_id=? AND note_id=?", folderID, noteID)
            try db.run("INSERT OR IGNORE INTO folder_exclusion VALUES(?,?)", folderID, noteID)
        }
    }

    /// The folder whose notes look most like this one: same series first, then the same people, then the same companies.
    /// Nothing once the note is in a folder or the user closed the suggestion.
    public func suggestedFolder(noteID: String) throws -> Folder? {
        guard let note = try note(noteID), let event = note.event, try folders(ofNote: noteID).isEmpty, try setting("no-folder-\(noteID)") == nil else { return nil }
        let people = Set(event.others.map(\.email)), domains = Set(event.others.map(\.domain)).subtracting(Company.publicMailDomains).subtracting([""])
        var best: (folder: Folder, score: Int)?
        for folder in try folders() {
            let score = try notes(inFolder: folder.id).compactMap(\.event).reduce(0) { total, other in
                let sameSeries = event.seriesID != nil && other.seriesID == event.seriesID
                return total + (sameSeries ? 10 : 0) + 3 * other.others.filter { people.contains($0.email) }.count + (other.others.contains { domains.contains($0.domain) } ? 1 : 0)
            }
            if score > (best?.score ?? 0) { best = (folder, score) }
        }
        return best?.folder
    }
    public func dismissFolderSuggestion(noteID: String) throws { try setSetting("no-folder-\(noteID)", "1") }

    public func rules(folderID: String) throws -> [FolderRule] {
        try db.query("SELECT id,folder_id,kind,value,label FROM folder_rule WHERE folder_id=?", folderID) {
            FolderRule(id: $0.string(0), folderID: $0.string(1), kind: FolderRule.Kind(rawValue: $0.string(2)) ?? .event, value: $0.string(3), label: $0.string(4))
        }
    }
    public func save(_ rule: FolderRule) throws {
        try db.run("INSERT OR IGNORE INTO folder_rule VALUES(?,?,?,?,?)", rule.id, rule.folderID, rule.kind.rawValue, rule.value, rule.label)
        for note in try notes() { try applyFolderRules(to: note) }
    }
    public func deleteRule(_ id: String) throws { try db.run("DELETE FROM folder_rule WHERE id=?", id) }

    func applyFolderRules(to note: Note) throws {
        guard let event = note.event else { return }
        try db.run("""
        INSERT OR IGNORE INTO folder_note SELECT folder_id, ?1 FROM folder_rule WHERE ((kind='series' AND value=?2) OR (kind='event' AND value=?3))
          AND folder_id NOT IN (SELECT folder_id FROM folder_exclusion WHERE note_id=?1)
        """, note.id, event.seriesID ?? "", event.id)
    }

    public func files(folderID: String) throws -> [FolderFile] {
        try db.query("SELECT id,folder_id,name,text FROM folder_file WHERE folder_id=? ORDER BY name", folderID) {
            FolderFile(id: $0.string(0), folderID: $0.string(1), name: $0.string(2), text: $0.string(3))
        }
    }
    public func save(_ file: FolderFile) throws { try db.run("INSERT OR REPLACE INTO folder_file VALUES(?,?,?,?)", file.id, file.folderID, file.name, file.text) }
    public func deleteFile(_ id: String) throws { try db.run("DELETE FROM folder_file WHERE id=?", id) }

    // MARK: Templates and recipes

    public func templates() throws -> [Template] {
        try db.query("SELECT json FROM template", []) { try Self.decode(Template.self, $0.string(0)) }.sorted { ($0.isBuiltin ? 0 : 1, $0.name) < ($1.isBuiltin ? 0 : 1, $1.name) }
    }
    public func save(_ template: Template) throws { try db.run("INSERT OR REPLACE INTO template VALUES(?,?)", template.id, try Self.encode(template)) }
    public func deleteTemplate(_ id: String) throws { try db.run("DELETE FROM template WHERE id=?", id) }

    public func recipes(includeDeleted: Bool = false) throws -> [Recipe] {
        try db.query("SELECT json FROM recipe \(includeDeleted ? "" : "WHERE deleted=0") ORDER BY name", []) { try Self.decode(Recipe.self, $0.string(0)) }
    }
    public func save(_ recipe: Recipe) throws {
        let name = recipe.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !recipe.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DatabaseError(code: 1, message: tr("A recipe needs a name and an instruction", "למתכון חייבים להיות שם והנחיה")) }
        guard try !recipes().contains(where: { $0.name == name && $0.id != recipe.id }) else { throw DatabaseError(code: 1, message: tr("There's already a recipe named \(name)", "כבר יש מתכון בשם \(name)")) }
        var saved = recipe; saved.name = name
        // A deleted recipe frees its name but stays readable for old chats.
        let key = saved.deleted ? "\(name)#\(saved.id)" : name
        try db.run("INSERT INTO recipe VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,deleted=excluded.deleted,json=excluded.json", saved.id, key, saved.deleted, try Self.encode(saved))
    }
    public func deleteRecipe(_ recipe: Recipe) throws { var gone = recipe; gone.deleted = true; try save(gone) }

    /// Rewrites the built-in templates and recipes in the current interface language. The user's own ones are left as they are.
    public func relabelLibrary() throws {
        let stored = Dictionary(try templates().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for template in Library.templates where stored[template.id]?.isBuiltin == true { try save(template) }
        let recipes = Dictionary(try recipes(includeDeleted: true).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for recipe in Library.recipes {
            guard let old = recipes[recipe.id], old.isBuiltin else { continue }
            var fresh = recipe; fresh.deleted = old.deleted
            try? save(fresh)
        }
    }

    // MARK: Tasks

    public func tasks() throws -> [TaskItem] {
        try db.query("""
        SELECT task.id,note_id,line_id,text,owner,done,created FROM task LEFT JOIN note ON note.id=task.note_id
        WHERE note.deleted_at IS NULL ORDER BY done, created DESC
        """, []) {
            TaskItem(id: $0.string(0), noteID: $0.optString(1), lineID: $0.optString(2), text: $0.string(3), owner: $0.optString(4), done: $0.bool(5), created: $0.date(6))
        }
    }
    public func save(_ task: TaskItem) throws {
        try db.run("INSERT INTO task VALUES(?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET text=excluded.text,owner=excluded.owner,done=excluded.done",
                   task.id, task.noteID, task.lineID, task.text, task.owner, task.done, task.created)
    }
    public func deleteTask(_ id: String) throws { try db.run("DELETE FROM task WHERE id=?", id) }

    /// Adds tasks of a summary once; the same action from a second template is not repeated.
    public func importTasks(from summary: Summary) throws {
        let known = Set(try tasks().filter { $0.noteID == summary.noteID }.map { HebrewText.normalize($0.text) })
        for action in summary.actions where !known.contains(HebrewText.normalize(action.action)) {
            try save(TaskItem(noteID: summary.noteID, lineID: action.id, text: action.action, owner: action.owner, created: summary.created))
        }
    }

    // MARK: Vocabulary

    public struct VocabularyEntry: Codable, Sendable, Hashable, Identifiable {
        public var id: String
        public var term: String
        /// Set only for dictation shortcuts: saying the term writes this text.
        public var replacement: String?
        public init(id: String = UUID().uuidString, term: String, replacement: String? = nil) { self.id = id; self.term = term; self.replacement = replacement }
    }
    public static let maximumReplacementLength = 2000

    public func vocabulary() throws -> [VocabularyEntry] {
        try db.query("SELECT id,term,replacement FROM vocabulary ORDER BY term", []) { VocabularyEntry(id: $0.string(0), term: $0.string(1), replacement: $0.optString(2)) }
    }
    public func save(_ entry: VocabularyEntry) throws {
        let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { throw DatabaseError(code: 1, message: tr("The term is empty", "המונח ריק")) }
        guard (entry.replacement?.count ?? 0) <= Self.maximumReplacementLength else { throw DatabaseError(code: 1, message: tr("The replacement text is longer than 2,000 characters", "טקסט ההחלפה ארוך מ-2,000 תווים")) }
        try db.run("DELETE FROM vocabulary WHERE term=? AND id<>?", term, entry.id)
        try db.run("INSERT OR REPLACE INTO vocabulary VALUES(?,?,?)", entry.id, term, entry.replacement)
    }
    public func deleteVocabulary(_ id: String) throws { try db.run("DELETE FROM vocabulary WHERE id=?", id) }
    public func hiddenTerms() throws -> Set<String> { Set(try db.query("SELECT term FROM hidden_term", []) { $0.string(0) }) }
    public func hideTerm(_ term: String) throws { try db.run("INSERT OR IGNORE INTO hidden_term VALUES(?)", term) }
}
