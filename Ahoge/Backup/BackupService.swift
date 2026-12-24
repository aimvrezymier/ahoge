import Foundation

/// What a restore did, for the report sheet.
struct RestoreReport: Equatable {
    var restoredManga = 0
    /// Names (or ids) of sources the backup's titles use that are not installed on this device.
    var missingSources: [String] = []
    /// Repositories that could not be added.
    var failedRepos: [String] = []
}

/// Turns the app's data into a `Backup` and merges a `Backup` back in (Mihon's restore behaviour).
@MainActor
enum BackupService {
    static func snapshot(of repo: LibraryRepository, store: ExtensionStore, defaults: UserDefaults, now: Date = Date()) -> Backup {
        let history = repo.historyByChapter()
        let excluded = repo.excludedScanlatorsByManga()
        let categoryNames = repo.categories.sorted { $0.sort < $1.sort }

        let manga = repo.mangaForBackup().map { manga -> BackupManga in
            let ids = repo.categoryIds(of: manga)
            let own = PerSeriesReaderSettings.values(for: manga.key, in: defaults)
            return BackupManga(
                sourceId: manga.sourceId,
                url: manga.url,
                title: manga.title,
                cover: manga.coverUrl,
                author: manga.author,
                artist: manga.artist,
                summary: manga.summary,
                genres: manga.genres,
                status: manga.status,
                inLibrary: manga.inLibrary,
                dateAdded: manga.dateAdded,
                notes: manga.notes,
                updateInterval: manga.updateInterval,
                categories: categoryNames.filter { ids.contains($0.id) }.map(\.name),
                excludedScanlators: excluded[manga.key] ?? [],
                customCoverData: manga.customCover.flatMap(CoverStore.data(for:))?.base64EncodedString(),
                chapters: manga.sortedChapters.map { chapter in
                    BackupChapter(
                        url: chapter.url,
                        name: chapter.name,
                        number: chapter.number,
                        scanlator: chapter.scanlator,
                        dateUpload: chapter.dateUpload,
                        sourceOrder: chapter.sourceOrder,
                        read: chapter.read,
                        bookmark: chapter.bookmark,
                        lastPageRead: chapter.lastPageRead,
                        lastRead: history[chapter.key]?.lastRead,
                        timeRead: history[chapter.key]?.timeRead ?? 0
                    )
                },
                readerMode: own.mode?.rawValue,
                readerOrientation: own.orientation?.rawValue,
                chapterDisplay: own.chapterDisplay
            )
        }

        var preferences: [String: PreferenceValue] = [:]
        for name in Pref.backupNames {
            if let value = PreferenceValue(stored: defaults.object(forKey: name)) { preferences[name] = value }
        }

        return Backup(
            createdAt: now,
            manga: manga,
            categories: categoryNames.enumerated().map { index, category in
                BackupCategory(name: category.name, sort: index, flags: category.flags, sortMode: category.sortMode)
            },
            repos: store.repos.map(\.url),
            installedSourceIds: store.installed.map(\.id),
            preferences: preferences
        )
    }

    /// A `.ahbk` file, or a Mihon/Tachiyomi `.tachibk` one (matched to `sources` by name), as a `Backup`.
    static func load(_ data: Data, sources: [RepoSource]) throws -> Backup {
        do {
            return try BackupCodec.decode(data)
        } catch BackupError.notABackup {
            return try MihonBackupImporter.decode(data, sources: sources).backup
        }
    }

    /// Adds and merges; nothing already on the device is removed. Repositories are added first and
    /// sources the backup had installed are installed when a repository lists them. Settings are
    /// overwritten only with `includingSettings`.
    static func restore(_ backup: Backup, into repo: LibraryRepository, store: ExtensionStore, defaults: UserDefaults, includingSettings: Bool) async -> RestoreReport {
        var report = RestoreReport()

        for url in backup.repos.map(ExtensionStore.currentURL) where !store.repos.contains(where: { $0.url == url }) {
            do { try await store.addRepo(url) } catch { report.failedRepos.append(url) }
        }
        for id in backup.installedSourceIds where !store.installed.contains(where: { $0.id == id }) {
            if let row = store.rows().first(where: { $0.source.id == id && $0.state == .available }) {
                try? await store.install(row.source, from: row.repoURL)
            }
        }

        for category in backup.categories.sorted(by: { $0.sort < $1.sort }) {
            repo.categoryId(named: category.name, creating: category)
        }
        for item in backup.manga {
            repo.restoreManga(item)
            // Per-title settings are library data, so they come back either way, but never replace this device's.
            let key = LibraryManga.makeKey(sourceId: item.sourceId, url: item.url)
            var own = PerSeriesReaderSettings.values(for: key, in: defaults)
            own.mode = own.mode ?? item.readerMode.flatMap(ReadingMode.init)
            own.orientation = own.orientation ?? item.readerOrientation.flatMap(ReaderOrientation.init)
            own.chapterDisplay = own.chapterDisplay ?? item.chapterDisplay
            PerSeriesReaderSettings.set(own, for: key, in: defaults)
            report.restoredManga += 1
        }

        for (name, value) in backup.preferences where includingSettings && Pref.backupNames.contains(name) {
            defaults.set(value.stored, forKey: name)
        }

        let installed = Set(store.installed.map(\.id))
        var missing: [String: String] = [:]
        for item in backup.manga where !installed.contains(item.sourceId) {
            missing[item.sourceId] = item.sourceName ?? item.sourceId
        }
        report.missingSources = missing.values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return report
    }
}
