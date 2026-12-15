import Foundation

/// Fetches a title's details and chapter list from its source and saves them. The manga page, the
/// migrate sheet and the library update all refresh through here, so they follow the same rules.
@MainActor
struct TitleRefresh {
    let repo: LibraryRepository
    let sources: SourceManager

    struct Result {
        /// The saved title, the same object the repository hands out.
        let manga: LibraryManga
        /// Chapters this fetch added. A chapter whose URL changed is not new, and nothing is new
        /// on a title's first fetch.
        let newChapters: [ChapterRecord]
    }

    /// Throws when the source or its chapter list fails; then nothing is saved. A failing details
    /// call does not stop the chapters: the title keeps its old details (or `ref`'s for a new one).
    /// It does throw when the title is not saved yet and `ref` has no title, as the title would be blank.
    /// - Parameters:
    ///   - metadata: false skips the details call ("Refresh metadata" off in the library update).
    ///   - keepTitle: saves the details but keeps the saved title.
    func refresh(_ ref: MangaRef, metadata: Bool = true, keepTitle: Bool = false) async throws -> Result {
        let source = try await sources.source(ref.sourceId)
        var details: MangaDetails?
        if metadata {
            do {
                details = try await source.details(url: ref.url)
            } catch {
                // A title not saved yet with no title to fall back on (a deep link) would be saved blank.
                if ref.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, repo.manga(sourceId: ref.sourceId, url: ref.url) == nil {
                    throw error
                }
                // A cancelled run stops at the chapters call below; only real failures are logged.
                if !Task.isCancelled {
                    AppLog.logger.error("Details failed for \(ref.title, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        let chapters = try await source.chapters(url: ref.url)
        let manga = details.map { repo.upsert(sourceId: ref.sourceId, url: ref.url, details: $0, keepTitle: keepTitle) }
            ?? repo.upsert(sourceId: ref.sourceId, url: ref.url, title: ref.title, cover: ref.cover)
        let before = Set(manga.chapters.map(\.key))
        let carried = Set(repo.applyChapters(chapters, to: manga).values)
        let new = before.isEmpty ? [] : manga.chapters.filter { !before.contains($0.key) && !carried.contains($0.key) }
        return Result(manga: manga, newChapters: new)
    }
}
