import Foundation

/// Repositories, their indexes, and installed source scripts (stored in Application Support).
@MainActor
final class ExtensionStore: ObservableObject {
    static let defaultRepoURL = movedTo + "repo/index.json"
    private nonisolated static let movedFrom = "https://raw.githubusercontent.com/QuackyPROG/ahoge-extension/"
    private nonisolated static let movedTo = "https://raw.githubusercontent.com/aimvrezymier/ahoge-extension/"

    /// The address after Ahoge's own repository moved on GitHub. Saved lists, backups and links may still hold the old one.
    nonisolated static func currentURL(_ url: String) -> String {
        url.hasPrefix(movedFrom) ? movedTo + url.dropFirst(movedFrom.count) : url
    }

    private struct State: Codable {
        var repos: [ExtensionRepo] = []
        var installed: [InstalledSource] = []
    }

    @Published private(set) var repos: [ExtensionRepo] = []
    @Published private(set) var installed: [InstalledSource] = []
    @Published private(set) var indexes: [String: RepoIndex] = [:]
    @Published private(set) var lastError: String?
    @Published private(set) var isRefreshing = false

    private let directory: URL
    private let client: RepoClient
    /// Set when state.json exists but did not load: saving now would wipe the user's list, so it is off until restart.
    private var saveBlocked: String?

    nonisolated static func defaultDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Extensions")
    }

    init(directory: URL = ExtensionStore.defaultDirectory(), client: RepoClient = RepoClient(transport: URLSessionTransport.shared)) {
        self.directory = directory
        self.client = client
        load()
    }

    // MARK: Repositories

    func addRepo(_ urlString: String) async throws {
        let url = Self.currentURL(urlString.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !repos.contains(where: { $0.url == url }) else { throw RepoError.duplicate(url) }
        let index = try await client.fetchIndex(url)
        repos.append(ExtensionRepo(url: url, name: index.name))
        indexes[url] = index
        save()
    }

    /// Installed sources keep working after their repository is removed, unless asked to go too.
    func removeRepo(_ url: String, uninstallingSources: Bool = false) {
        if uninstallingSources {
            for item in installed where item.repoURL == url { uninstall(item.id) }
        }
        repos.removeAll { $0.url == url }
        indexes[url] = nil
        save()
    }

    func installedCount(fromRepo url: String) -> Int {
        installed.filter { $0.repoURL == url }.count
    }

    /// Re-fetches every repository index; a failing repository keeps its last good index.
    func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        var failures: [String] = []
        for repo in repos {
            do {
                let index = try await client.fetchIndex(repo.url)
                indexes[repo.url] = index
                if let i = repos.firstIndex(of: repo) { repos[i].name = index.name }
            } catch {
                failures.append("\(repo.name): \(error.localizedDescription)")
            }
        }
        lastError = failures.isEmpty ? nil : failures.joined(separator: "\n")
        save()
    }

    // MARK: Sources

    func install(_ source: RepoSource, from repoURL: String) async throws {
        guard source.runtime <= JSHost.runtimeVersion else { throw RepoError.requiresNewerApp(source.id) }
        let data = try await client.downloadScript(for: source, indexURL: repoURL)
        try FileManager.default.createDirectory(at: scriptsDirectory, withIntermediateDirectories: true)
        try data.write(to: scriptURL(source.id), options: .atomic)
        let entry = InstalledSource(
            id: source.id,
            repoURL: repoURL,
            name: source.name,
            lang: source.lang,
            version: source.version,
            nsfw: source.nsfw,
            baseUrl: source.baseUrl,
            iconURL: source.icon.flatMap { RepoClient.resolve($0, indexURL: repoURL) },
            sha256: source.sha256
        )
        installed.removeAll { $0.id == source.id }
        installed.append(entry)
        save()
    }

    func uninstall(_ id: String) {
        // A blocked store does not know what is installed, so it leaves scripts alone.
        if saveBlocked != nil { return save() }
        try? FileManager.default.removeItem(at: scriptURL(id))
        installed.removeAll { $0.id == id }
        save()
    }

    func scriptText(for id: String) throws -> String {
        let data = try Data(contentsOf: scriptURL(id))
        return String(decoding: data, as: UTF8.self)
    }

    /// One row per source id across all repositories (first repository wins), plus installed
    /// sources whose repository index is not loaded.
    func rows() -> [ExtensionRow] {
        var rows: [ExtensionRow] = []
        var seen = Set<String>()
        for repo in repos {
            guard let index = indexes[repo.url] else { continue }
            for source in index.sources where seen.insert(source.id).inserted {
                rows.append(ExtensionRow(
                    source: source,
                    repoURL: repo.url,
                    iconURL: source.icon.flatMap { RepoClient.resolve($0, indexURL: repo.url) },
                    state: state(of: source)
                ))
            }
        }
        for item in installed where !seen.contains(item.id) {
            let source = RepoSource(
                id: item.id, name: item.name, lang: item.lang, version: item.version, runtime: JSHost.runtimeVersion,
                nsfw: item.nsfw, baseUrl: item.baseUrl, icon: nil, script: "", sha256: item.sha256,
                health: .init(status: "unknown", checkedAt: nil)
            )
            rows.append(ExtensionRow(source: source, repoURL: item.repoURL, iconURL: item.iconURL, state: .installed))
        }
        return rows.sorted { $0.source.name.localizedCaseInsensitiveCompare($1.source.name) == .orderedAscending }
    }

    private func state(of source: RepoSource) -> ExtensionState {
        if let item = installed.first(where: { $0.id == source.id }) {
            return item.sha256 == source.sha256 ? .installed : .updateAvailable
        }
        return source.runtime > JSHost.runtimeVersion ? .requiresAppUpdate : .available
    }

    // MARK: Persistence

    private var stateURL: URL { directory.appendingPathComponent("state.json") }
    private var scriptsDirectory: URL { directory.appendingPathComponent("scripts") }
    private func scriptURL(_ id: String) -> URL { scriptsDirectory.appendingPathComponent("\(id).js") }

    private func load() {
        let data: Data
        do {
            data = try Data(contentsOf: stateURL)
        } catch CocoaError.fileReadNoSuchFile {
            return
        } catch {
            saveBlocked = "The extension list could not be read (\(error.localizedDescription)). Changes will not be saved until the app restarts."
            lastError = saveBlocked
            return
        }
        do {
            let state = try JSONDecoder().decode(State.self, from: data)
            var seen = Set<String>()
            repos = state.repos
                .map { ExtensionRepo(url: Self.currentURL($0.url), name: $0.name) }
                .filter { seen.insert($0.url).inserted }
            installed = state.installed.map { item in
                var item = item
                item.repoURL = Self.currentURL(item.repoURL)
                item.iconURL = item.iconURL.map(Self.currentURL)
                return item
            }
        } catch {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let copy = directory.appendingPathComponent("state.json.unreadable-\(formatter.string(from: Date()))")
            if (try? FileManager.default.moveItem(at: stateURL, to: copy)) != nil {
                saveBlocked = "The extension list was unreadable. A copy was kept as \(copy.lastPathComponent) in the app's Extensions folder. Changes will not be saved until the app restarts."
            } else {
                saveBlocked = "The extension list could not be read. Changes will not be saved until the app restarts."
            }
            lastError = saveBlocked
        }
    }

    private func save() {
        if let saveBlocked {
            lastError = saveBlocked
            return
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(State(repos: repos, installed: installed))
            try data.write(to: stateURL, options: .atomic)
        } catch {
            lastError = "Could not save extensions: \(error.localizedDescription)"
        }
    }
}
