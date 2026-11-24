import SwiftUI

/// Builds the services that need the library database, or keeps the error that stopped it, so a
/// database that cannot open shows an error screen instead of crashing the app.
@MainActor
final class AppServices: ObservableObject {
    struct Loaded {
        let library: LibraryRepository
        let downloads: DownloadManager
        let updater: LibraryUpdater
    }

    enum State {
        case loading
        case loaded(Loaded)
        case failed(Error)
    }

    @Published private(set) var state: State = .loading
    private let extensions: ExtensionStore
    private let sources: SourceManager
    private let open: @MainActor () async throws -> LibraryRepository
    private let onLoaded: @MainActor (LibraryRepository) -> Void
    private var loadTask: Task<Void, Never>?

    init(
        extensions: ExtensionStore,
        sources: SourceManager,
        open: @escaping @MainActor () async throws -> LibraryRepository = { try await LibraryRepository.load() },
        onLoaded: @escaping @MainActor (LibraryRepository) -> Void = { AppNavigator.shared.restore(repo: $0) }
    ) {
        self.extensions = extensions
        self.sources = sources
        self.open = open
        self.onLoaded = onLoaded
        BackgroundRefresh.services = self
        load()
    }

    /// Starts a load (Retry on the error screen). Does nothing while one is running.
    func load() {
        if loadTask != nil { return }
        state = .loading
        loadTask = Task { @MainActor in
            defer { loadTask = nil }
            let library: LibraryRepository
            do {
                library = try await open()
            } catch {
                AppLog.logger.error("Could not open the library database: \(error.localizedDescription, privacy: .public)")
                state = .failed(error)
                return
            }
            if Pref.clearChapterCacheOnLaunch.value() {
                try? FileManager.default.removeItem(at: DownloadManager.defaultCache())
            }
            let downloads = DownloadManager(
                repo: library,
                sources: sources,
                transport: URLSessionTransport.shared,
                root: DownloadManager.defaultRoot(),
                cache: DownloadManager.defaultCache()
            )
            downloads.backgroundTransport = BackgroundTransport.shared
            let updater = LibraryUpdater()
            updater.downloads = downloads
            BackgroundRefresh.context = BackgroundRefresh.Context(repo: library, sources: sources, updater: updater, extensions: extensions)
            onLoaded(library)
            state = .loaded(Loaded(library: library, downloads: downloads, updater: updater))
        }
    }

    /// Waits for the current load and returns its result: the services, or nil if it failed.
    func ready() async -> Loaded? {
        await loadTask?.value
        if case .loaded(let loaded) = state { return loaded }
        return nil
    }
}

/// Shown while the library loads: the theme's background, and a spinner after 0.5 s.
struct LibraryLoadingView: View {
    @AppStorage(Pref.theme.name) private var theme = AppTheme.standard
    @AppStorage(Pref.themeMode.name) private var mode = ThemeMode.system
    @AppStorage(Pref.pureBlack.name) private var pureBlack = false
    @State private var showSpinner = false

    var body: some View {
        let palette = theme.palette(pureBlack: pureBlack)
        palette.background.color
            .ignoresSafeArea()
            .overlay {
                if showSpinner {
                    ProgressView().tint(palette.primary.color)
                }
            }
            .preferredColorScheme(mode.colorScheme)
            .task {
                try? await Task.sleep(for: .milliseconds(500))
                showSpinner = true
            }
    }
}

/// Shown instead of the app when the library database cannot open.
struct DatabaseErrorView: View {
    let error: Error
    let retry: () -> Void
    @State private var logFile: URL?

    var body: some View {
        VStack(spacing: 12) {
            Text("Could not open the library").font(.headline)
            ErrorStateView(error: error, retry: {
                retry()
                prepareLogs()
            })
            if let logFile {
                ShareLink("Share logs", item: logFile)
            }
        }
        .frame(maxHeight: .infinity)
        .onAppear(perform: prepareLogs)
    }

    private func prepareLogs() {
        logFile = try? AppLog.exportFile()
    }
}
