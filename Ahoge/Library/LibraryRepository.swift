import Combine
import Foundation
import GRDB

/// The library database. Each manga is loaded once and kept, so every view and the reader share
/// the same objects; changes go through here, which saves them and tells observing views.
@MainActor
final class LibraryRepository: ObservableObject {
    let db: any DatabaseWriter
    private var loaded: [String: LibraryManga] = [:]
    /// Keys looked up and not in the database, so a view asking every redraw costs no query.
    private var absent: Set<String> = []
    /// Categories in display order. Change them only through the category methods.
    var categories: [MangaCategory] = []
    /// Category ids by manga key; a library title missing here is in Default.
    var categoryLinks: [String: Set<Int64>] = [:]
    /// Every Updates entry, newest first; cleared whenever chapters are fetched or library membership changes.
    var updatesCache: [UpdateEntry]?
    /// Told when chapters are marked read by hand (not by finishing them in the reader), so
    /// downloads can remove them ("Remove after marked as read").
    var didMarkRead: (([ChapterRecord]) -> Void)?
    /// Told after a chapter fetch which chapters changed URL (old record, new record) and which
    /// left the source, so downloads can move or delete their files.
    var didReplaceChapters: ((_ carried: [(old: ChapterRecord, new: ChapterRecord)], _ removed: [ChapterRecord]) -> Void)?
    /// Where settings that change what is saved (incognito) are read; tests swap in their own.
    var preferences: UserDefaults = .standard
    /// The last write that failed, shown once by `RootView`; it clears it.
    @Published var lastWriteError: String?

    /// What launch reads from the database, read off the main thread.
    struct LibrarySnapshot {
        let library: [LibraryManga]
        let categories: [MangaCategory]
        let links: [(mangaKey: String, categoryId: Int64)]
    }

    /// Migrates `db` and reads the library titles with their chapters, the categories and the category links.
    nonisolated static func readSnapshot(_ db: any DatabaseWriter) throws -> LibrarySnapshot {
        let start = ContinuousClock.now
        try Self.migrator.migrate(db)
        let library = try db.read { db in
            try Self.withChapters(LibraryManga.filter(Column(LibraryManga.CodingKeys.inLibrary) == true).fetchAll(db), db)
        }
        let categories = try db.read { try MangaCategory.order(Column("sort")).fetchAll($0) }
        let links = try db.read { db in
            try Row.fetchAll(db, sql: "SELECT mangaKey, categoryId FROM mangaCategory").map { (mangaKey: $0["mangaKey"] as String, categoryId: $0["categoryId"] as Int64) }
        }
        PerfLog.shared.log("app", "library load \(PerfLog.ms(ContinuousClock.now - start)) ms, \(library.count) titles, \(library.reduce(0) { $0 + $1.chapters.count }) chapters, main \(Thread.isMainThread)")
        return LibrarySnapshot(library: library, categories: categories, links: links)
    }

    /// Fills the library, categories and links from a snapshot read earlier; no database reads.
    init(db: any DatabaseWriter, snapshot: LibrarySnapshot) {
        self.db = db
        for manga in snapshot.library { loaded[manga.key] = manga }
        categories = snapshot.categories
        for link in snapshot.links { categoryLinks[link.mangaKey, default: []].insert(link.categoryId) }
    }

    /// Library titles and their chapters are loaded up front; other manga on first lookup.
    convenience init(db: any DatabaseWriter) throws {
        self.init(db: db, snapshot: try Self.readSnapshot(db))
    }

    /// The on-device library (Application Support/library.sqlite).
    static func open() throws -> LibraryRepository {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try open(at: folder.appendingPathComponent("library.sqlite"))
    }

    static func open(at file: URL) throws -> LibraryRepository {
        try LibraryRepository(db: DatabaseQueue(path: file.path))
    }

    /// Opens Application Support/library.sqlite in a detached task.
    static func load() async throws -> LibraryRepository {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try await load(at: folder.appendingPathComponent("library.sqlite"))
    }

    /// Opens, migrates and reads `file` in a detached task, then builds the repository on the main actor.
    static func load(at file: URL) async throws -> LibraryRepository {
        let (db, snapshot) = try await Task.detached(priority: .userInitiated) {
            let db = try DatabaseQueue(path: file.path)
            return (db, try readSnapshot(db))
        }.value
        return LibraryRepository(db: db, snapshot: snapshot)
    }

    /// For tests and previews.
    static func inMemory() throws -> LibraryRepository {
        try LibraryRepository(db: DatabaseQueue())
    }

    /// Internal so tests can migrate a database only part of the way (`migrate(_:upTo:)`).
    nonisolated static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: LibraryManga.databaseTableName) { t in
                t.primaryKey("key", .text)
                t.column("sourceId", .text).notNull()
                t.column("url", .text).notNull()
                t.column("title", .text).notNull()
                t.column("coverUrl", .text).notNull()
                t.column("author", .text).notNull()
                t.column("artist", .text).notNull()
                t.column("summary", .text).notNull()
                t.column("genres", .text).notNull()
                t.column("status", .text).notNull()
                t.column("inLibrary", .boolean).notNull().indexed()
                t.column("dateAdded", .datetime)
                t.column("lastReadAt", .datetime)
                t.column("lastChapterFetch", .datetime)
            }
            try db.create(table: ChapterRecord.databaseTableName) { t in
                t.primaryKey("key", .text)
                t.column("mangaKey", .text).notNull().indexed().references(LibraryManga.databaseTableName, onDelete: .cascade)
                t.column("url", .text).notNull()
                t.column("name", .text).notNull()
                t.column("number", .double).notNull()
                t.column("dateUpload", .datetime)
                t.column("scanlator", .text)
                t.column("read", .boolean).notNull()
                t.column("lastPageRead", .integer).notNull()
                t.column("sourceOrder", .integer).notNull()
            }
        }
        migrator.registerMigration("v2") { db in
            try db.alter(table: ChapterRecord.databaseTableName) { t in
                t.add(column: "dateFetch", .datetime)
            }
            try db.create(table: "category") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("sort", .integer).notNull()
            }
            try db.create(table: "mangaCategory") { t in
                t.column("mangaKey", .text).notNull().references(LibraryManga.databaseTableName, onDelete: .cascade)
                t.column("categoryId", .integer).notNull().indexed().references("category", onDelete: .cascade)
                t.primaryKey(["mangaKey", "categoryId"])
            }
            try db.create(table: "history") { t in
                t.primaryKey("chapterKey", .text).references(ChapterRecord.databaseTableName, onDelete: .cascade)
                t.column("mangaKey", .text).notNull().indexed().references(LibraryManga.databaseTableName, onDelete: .cascade)
                t.column("lastRead", .datetime).notNull().indexed()
            }
        }
        migrator.registerMigration("v3") { db in
            try db.alter(table: ChapterRecord.databaseTableName) { t in
                t.add(column: "bookmark", .boolean).notNull().defaults(to: false)
            }
            try db.alter(table: LibraryManga.databaseTableName) { t in
                t.add(column: "notes", .text).notNull().defaults(to: "")
                t.add(column: "customCover", .text)
                t.add(column: "updateInterval", .integer)
                t.add(column: "nextUpdate", .datetime)
                t.add(column: "chapterFlags", .integer).notNull().defaults(to: 0)
            }
            // `sort` is already the display order here, so the per-category sort is `sortMode`.
            try db.alter(table: "category") { t in
                t.add(column: "flags", .integer).notNull().defaults(to: 0)
                t.add(column: "sortMode", .text)
            }
            try db.alter(table: "history") { t in
                t.add(column: "timeRead", .integer).notNull().defaults(to: 0)
            }
            try db.create(table: "excludedScanlator") { t in
                t.column("mangaKey", .text).notNull().references(LibraryManga.databaseTableName, onDelete: .cascade)
                t.column("scanlator", .text).notNull()
                t.primaryKey(["mangaKey", "scanlator"])
            }
            try db.create(table: "download") { t in
                t.primaryKey("chapterKey", .text).references(ChapterRecord.databaseTableName, onDelete: .cascade)
                t.column("mangaKey", .text).notNull().indexed()
                t.column("state", .integer).notNull()
                t.column("pageCount", .integer).notNull()
                t.column("bytes", .integer).notNull()
                t.column("dateAdded", .datetime).notNull()
            }
        }
        return migrator
    }

    private nonisolated static func withChapters(_ manga: [LibraryManga], _ db: Database) throws -> [LibraryManga] {
        let byKey = Dictionary(manga.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let chapters = try ChapterRecord.filter(byKey.keys.contains(Column(ChapterRecord.CodingKeys.mangaKey))).fetchAll(db)
        for chapter in chapters {
            guard let owner = byKey[chapter.mangaKey] else { continue }
            chapter.manga = owner
            owner.chapters.append(chapter)
        }
        for owner in manga { owner.refreshUnreadCount() }
        return manga
    }

    /// Titles saved to the Library.
    var library: [LibraryManga] { loaded.values.filter(\.inLibrary) }

    func manga(sourceId: String, url: String) -> LibraryManga? {
        manga(key: LibraryManga.makeKey(sourceId: sourceId, url: url))
    }

    func manga(key: String) -> LibraryManga? {
        if let manga = loaded[key] { return manga }
        guard !absent.contains(key) else { return nil }
        let found = try? db.read { db in
            try LibraryManga.fetchOne(db, key: key).map { try Self.withChapters([$0], db)[0] }
        }
        if let found { loaded[key] = found } else { absent.insert(key) }
        return found
    }

    @discardableResult
    func upsert(sourceId: String, url: String, title: String, cover: String) -> LibraryManga {
        if let existing = manga(sourceId: sourceId, url: url) { return existing }
        let manga = LibraryManga(sourceId: sourceId, url: url, title: title, coverUrl: cover)
        objectWillChange.send()
        loaded[manga.key] = manga
        absent.remove(manga.key)
        write { try manga.insert($0) }
        return manga
    }

    @discardableResult
    func upsert(sourceId: String, url: String, details: MangaDetails, keepTitle: Bool = false) -> LibraryManga {
        let manga = upsert(sourceId: sourceId, url: url, title: details.title, cover: details.cover)
        objectWillChange.send()
        if !details.title.isEmpty, !keepTitle { manga.title = details.title }
        if !details.cover.isEmpty { manga.coverUrl = details.cover }
        // A source that returns a field empty (or status "unknown") keeps what was there.
        func filled(_ new: String, else old: String) -> String {
            new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? old : new
        }
        manga.author = filled(details.author, else: manga.author)
        manga.artist = filled(details.artist, else: manga.artist)
        manga.summary = filled(details.description, else: manga.summary)
        if !details.genres.isEmpty { manga.genres = details.genres }
        if details.status != "unknown" { manga.status = details.status }
        write { try manga.update($0) }
        return manga
    }

    /// Returns the chapters whose URL changed and kept their state: old chapter key → new chapter key.
    @discardableResult
    func applyChapters(_ fetched: [SourceChapter], to manga: LibraryManga) -> [String: String] {
        // An empty list from a manga that had chapters is a source failure (Mihon treats it as an
        // error); applying it would delete every chapter, its read state and its history.
        if fetched.isEmpty && !manga.chapters.isEmpty { return [:] }
        updatesCache = nil
        objectWillChange.send()
        let existing = manga.chapters
        let merged = ChapterMerge.merge(existing: existing.map(\.state), fetched: fetched)
        let byURL = Dictionary(existing.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        let markDuplicates = Pref.markDuplicateRead.value(in: preferences)
        let readNumbers = Set(existing.filter(\.read).map(\.number))
        let keep = Set(merged.map(\.url))
        let removed = existing.filter { !keep.contains($0.url) }
        let carriedFrom = Dictionary(ChapterMerge.carries(existing: existing.map(\.state), fetched: fetched).compactMap { old, new in
            byURL[old].map { (new, $0) }
        }, uniquingKeysWith: { first, _ in first })
        var carried: [(old: ChapterRecord, new: ChapterRecord)] = []
        manga.chapters = merged.map { state in
            if let record = byURL[state.url] {
                record.objectWillChange.send()
                record.apply(state)
                return record
            }
            let record = ChapterRecord(manga: manga, state: state)
            if let old = carriedFrom[state.url] {
                record.bookmark = old.bookmark
                carried.append((old, record))
            } else if markDuplicates, record.number >= 0, readNumbers.contains(record.number) {
                // The same chapter from another group: already read once (Mihon's "mark duplicate chapters read").
                record.read = true
            }
            return record
        }
        let now = Date()
        manga.lastChapterFetch = now
        manga.nextUpdate = ReleasePredictor.nextUpdate(for: manga, lastFetch: now)
        manga.refreshUnreadCount()
        write { db in
            // upsert: a chapter key already stored under another manga moves here, as SwiftData's unique key did.
            for record in manga.chapters { try record.upsert(db) }
            // Before the old rows go, or their history cascades with them.
            for (old, new) in carried {
                try db.execute(sql: "UPDATE history SET chapterKey = ? WHERE chapterKey = ?", arguments: [new.key, old.key])
                try db.execute(sql: "UPDATE download SET chapterKey = ? WHERE chapterKey = ?", arguments: [new.key, old.key])
            }
            for record in removed { try record.delete(db) }
            try manga.update(db)
        }
        let carriedKeys = Set(carried.map(\.old.key))
        let gone = removed.filter { !carriedKeys.contains($0.key) }
        if !carried.isEmpty || !gone.isEmpty { didReplaceChapters?(carried, gone) }
        return Dictionary(carried.map { ($0.old.key, $0.new.key) }, uniquingKeysWith: { first, _ in first })
    }

    func setInLibrary(_ manga: LibraryManga, _ value: Bool) {
        updatesCache = nil
        objectWillChange.send()
        manga.inLibrary = value
        manga.dateAdded = value ? (manga.dateAdded ?? Date()) : nil
        if !value { categoryLinks[manga.key] = nil }
        write { db in
            try manga.update(db)
            if !value { try db.execute(sql: "DELETE FROM mangaCategory WHERE mangaKey = ?", arguments: [manga.key]) }
        }
    }

    func setRead(_ chapters: [ChapterRecord], _ read: Bool) {
        objectWillChange.send()
        for chapter in chapters {
            chapter.objectWillChange.send()
            chapter.read = read
            if !read { chapter.lastPageRead = 0 }
        }
        refreshCounts(of: chapters)
        write { db in
            for chapter in chapters { try chapter.update(db) }
        }
        if read { didMarkRead?(chapters) }
    }

    /// Marks this chapter and every older one (higher sourceOrder) as read.
    func markPreviousRead(_ chapter: ChapterRecord, in manga: LibraryManga) {
        setRead(manga.chapters.filter { $0.sourceOrder >= chapter.sourceOrder }, true)
    }

    func saveProgress(_ chapter: ChapterRecord, page: Int, pageCount: Int) {
        guard !savesNothing() else { return }
        guard chapter.lastPageRead != page || (page >= pageCount - 1 && !chapter.read) else { return }
        chapter.objectWillChange.send()
        let wasRead = chapter.read
        chapter.lastPageRead = page
        if page >= pageCount - 1 { chapter.read = true }
        // Only a read flip changes unread counts and badges elsewhere; plain page turns stay local to the row.
        if chapter.read && !wasRead { objectWillChange.send() }
        chapter.manga?.refreshUnreadCount()
        let manga = chapter.manga
        let now = Date()
        manga?.lastReadAt = now
        write { db in
            try chapter.update(db)
            try manga?.update(db)
            try Self.upsertHistory(chapter, at: now, db)
        }
    }

    private func refreshCounts(of chapters: [ChapterRecord]) {
        var seen = Set<ObjectIdentifier>()
        for case let manga? in chapters.map(\.manga) where seen.insert(ObjectIdentifier(manga)).inserted {
            manga.refreshUnreadCount()
        }
    }

    /// Never throws, so call sites stay simple; a failure is logged and kept in `lastWriteError` for the alert.
    func write(_ updates: (Database) throws -> Void) {
        do {
            try db.write(updates)
        } catch {
            AppLog.logger.error("Database write failed: \(error.localizedDescription, privacy: .public)")
            lastWriteError = error.localizedDescription
        }
    }
}

// MARK: Clear database (Mihon's "Clear database")
extension LibraryRepository {
    /// Titles that are only here because they were opened, not saved: source id and key. Titles with
    /// downloads stay (their files are not tied to this table), and `keepStarted` spares those with a read,
    /// partly read or bookmarked chapter or with history.
    private func clearable(keepStarted: Bool) -> [(sourceId: String, key: String)] {
        var sql = "SELECT sourceId, key FROM manga WHERE inLibrary = 0 AND key NOT IN (SELECT mangaKey FROM download)"
        if keepStarted {
            sql += " AND key NOT IN (SELECT mangaKey FROM chapter WHERE read = 1 OR lastPageRead > 0 OR bookmark = 1)"
            sql += " AND key NOT IN (SELECT mangaKey FROM history)"
        }
        let rows = (try? db.read { try Row.fetchAll($0, sql: sql) }) ?? []
        return rows.map { (sourceId: $0["sourceId"] as String, key: $0["key"] as String) }
    }

    /// How many titles `clearNonLibrary` would remove, per source id.
    func nonLibraryCounts(keepStarted: Bool) -> [String: Int] {
        clearable(keepStarted: keepStarted).reduce(into: [:]) { $0[$1.sourceId, default: 0] += 1 }
    }

    /// Removes non-library titles of `sources` with their chapters and history; returns how many went.
    @discardableResult
    func clearNonLibrary(sources: Set<String>, keepStarted: Bool) -> Int {
        let keys = clearable(keepStarted: keepStarted).filter { sources.contains($0.sourceId) }.map(\.key)
        guard !keys.isEmpty else { return 0 }
        updatesCache = nil
        objectWillChange.send()
        var covers: Set<String> = []
        write { db in
            for key in keys {
                if let cover = try String.fetchOne(db, sql: "SELECT customCover FROM manga WHERE key = ?", arguments: [key]) { covers.insert(cover) }
                try db.execute(sql: "DELETE FROM manga WHERE key = ?", arguments: [key])
            }
        }
        for key in keys {
            loaded[key] = nil
            absent.insert(key)
            PerSeriesReaderSettings.remove(for: key, in: preferences)
        }
        for cover in covers { deleteCoverFileIfUnused(cover) }
        return keys.count
    }
}
