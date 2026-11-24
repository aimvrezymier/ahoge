import Foundation

/// Creates one ScriptSource per installed source and reuses it until the script changes.
@MainActor
final class SourceManager: ObservableObject {
    private let extensions: ExtensionStore
    private var cache: [String: (sha256: String, source: ScriptSource)] = [:]
    private var building: [String: (sha256: String, task: Task<ScriptSource, Error>)] = [:]

    init(extensions: ExtensionStore) {
        self.extensions = extensions
    }

    /// The folder source is always there and is not an extension, so it never shows in `extensions.installed`.
    let local = LocalSource()

    func installed(_ id: String) -> InstalledSource? {
        if id == LocalSource.id { return LocalSource.info }
        return extensions.installed.first { $0.id == id }
    }

    func source(_ id: String) async throws -> any MangaSource {
        if id == LocalSource.id { return local }
        guard let info = installed(id) else { throw SourceError.notInstalled(id) }
        if let hit = cache[id], hit.sha256 == info.sha256 { return hit.source }
        if let pending = building[id], pending.sha256 == info.sha256 {
            return try await pending.task.value
        }
        let script = try extensions.scriptText(for: id)
        let jar = CookieJar()
        jar.seed(SharedCookies.cookies(forBaseURL: info.baseUrl))
        let sha256 = info.sha256
        let task = Task { try await ScriptSource.make(script: script, http: HTTPClient(jar: jar)) }
        building[id] = (sha256, task)
        do {
            let source = try await task.value
            let current = building[id]?.task == task
            if current { building[id] = nil }
            PerfLog.shared.log("source", "build \(id) \(PerfLog.ms(source.host.buildTiming.duration)) ms, main \(source.host.buildTiming.onMain)")
            source.applyPreferences(json: SourcePreferenceStore.json(for: id))
            if current {
                source.onTimeout = { [weak self, weak source] in
                    Task { @MainActor in
                        if let self, let source { self.sourceTimedOut(id, source) }
                    }
                }
                cache[id] = (sha256, source)
            }
            return source
        } catch {
            if building[id]?.task == task { building[id] = nil }
            throw error
        }
    }

    /// Drops `source` from the cache if it is still the cached instance for `id`.
    func sourceTimedOut(_ id: String, _ source: ScriptSource) {
        if cache[id]?.source === source { cache[id] = nil }
    }

    /// Called after the web view: persists the cookies and hands them to running sources.
    func importWebCookies(_ cookies: [HTTPCookie]) {
        SharedCookies.store(cookies)
        for entry in cache.values { entry.source.host.http.jar.seed(cookies) }
    }

    /// Hands a source's changed settings to its running instance; a new instance reads them on creation.
    func preferencesChanged(_ id: String) {
        cache[id]?.source.applyPreferences(json: SourcePreferenceStore.json(for: id))
    }

    /// Drops one source's running instance, so its next call starts with fresh cookies.
    func resetSession(_ id: String) {
        cache[id] = nil
        building[id] = nil
    }

    func resetSessions() {
        cache.removeAll()
        building.removeAll()
    }
}
