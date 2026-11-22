import Foundation
import GRDB

/// The last chapter read of one manga (a row of Mihon's History).
struct HistoryEntry: Identifiable {
    let manga: LibraryManga
    let chapter: ChapterRecord
    let lastRead: Date
    var id: String { manga.key }

    /// Mihon's resume: this chapter until it is finished, then the next one (nil when none is newer).
    var resumeChapter: ChapterRecord? {
        guard chapter.read else { return chapter }
        return manga.chapters.filter { $0.sourceOrder < chapter.sourceOrder }.max { $0.sourceOrder < $1.sourceOrder }
    }
}

extension LibraryRepository {
    /// Notes that `chapter` is being read, for History and the "Last read" sort.
    func recordHistory(_ chapter: ChapterRecord, at date: Date = Date()) {
        guard !savesNothing() else { return }
        let manga = chapter.manga
        manga?.lastReadAt = date
        write { db in
            try Self.upsertHistory(chapter, at: date, db)
            try manga?.update(db)
        }
    }

    nonisolated static func upsertHistory(_ chapter: ChapterRecord, at date: Date, _ db: Database) throws {
        try db.execute(
            sql: "INSERT INTO history (chapterKey, mangaKey, lastRead) VALUES (?, ?, ?) ON CONFLICT(chapterKey) DO UPDATE SET lastRead = excluded.lastRead, mangaKey = excluded.mangaKey",
            arguments: [chapter.key, chapter.mangaKey, date]
        )
    }

    /// One entry per manga — its latest chapter — newest first.
    func history(sourceId: String? = nil) -> [HistoryEntry] {
        let rows = (try? db.read { db in
            // With a single MAX(), SQLite takes the other columns from the row holding the maximum.
            try Row.fetchAll(db, sql: "SELECT chapterKey, mangaKey, MAX(lastRead) AS lastRead FROM history GROUP BY mangaKey ORDER BY lastRead DESC")
        }) ?? []
        let entries: [HistoryEntry] = rows.compactMap { row in
            let chapterKey: String = row["chapterKey"]
            guard let manga = manga(key: row["mangaKey"]),
                  let chapter = manga.chapters.first(where: { $0.key == chapterKey }),
                  let lastRead = row["lastRead"] as Date? else { return nil }
            return HistoryEntry(manga: manga, chapter: chapter, lastRead: lastRead)
        }
        guard let sourceId else { return entries.filter { !hiddenFromHistory(sourceId: $0.manga.sourceId) } }
        return entries.filter { $0.manga.sourceId == sourceId }
    }

    func removeHistory(chapterKey: String) {
        objectWillChange.send()
        write { try $0.execute(sql: "DELETE FROM history WHERE chapterKey = ?", arguments: [chapterKey]) }
    }

    func removeHistory(mangaKey: String) {
        objectWillChange.send()
        write { try $0.execute(sql: "DELETE FROM history WHERE mangaKey = ?", arguments: [mangaKey]) }
    }

    func clearHistory(sourceId: String? = nil) {
        objectWillChange.send()
        guard let sourceId else {
            // The main History clears only what it shows: per-source incognito sources keep their history.
            let hidden = Pref.incognitoSources.value(in: preferences)
            guard !hidden.isEmpty else {
                write { try $0.execute(sql: "DELETE FROM history") }
                return
            }
            let placeholders = hidden.map { _ in "?" }.joined(separator: ", ")
            write {
                try $0.execute(
                    sql: "DELETE FROM history WHERE mangaKey NOT IN (SELECT key FROM manga WHERE sourceId IN (\(placeholders)))",
                    arguments: StatementArguments(hidden)
                )
            }
            return
        }
        write { try $0.execute(sql: "DELETE FROM history WHERE mangaKey IN (SELECT key FROM manga WHERE sourceId = ?)", arguments: [sourceId]) }
    }
}

extension LibraryRepository {
    /// Adds active reading time to a chapter's history row (the row exists once the reader has opened it).
    func addReadingTime(_ seconds: Int, to chapter: ChapterRecord) {
        guard seconds > 0, !savesNothing() else { return }
        write { try $0.execute(sql: "UPDATE history SET timeRead = timeRead + ? WHERE chapterKey = ?", arguments: [seconds, chapter.key]) }
    }
}
