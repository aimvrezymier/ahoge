import SwiftUI

/// Mihon's History: the last chapter read of each manga, newest first, by day.
struct HistoryView: View {
    @EnvironmentObject private var repo: LibraryRepository
    @EnvironmentObject private var sources: SourceManager
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var navigator: AppNavigator
    @AppStorage(Pref.downloadedOnly.name) private var downloadedOnly = false
    @State private var entries: [HistoryEntry] = []
    @State private var search = ""
    @State private var target: HistoryEntry?
    @State private var confirmRemove = false
    @State private var confirmClear = false
    @State private var incognito = false

    let sourceId: String?

    init(sourceId: String? = nil) {
        self.sourceId = sourceId
    }

    var body: some View {
        if sourceId == nil {
            NavigationStack(path: navigator.binding(for: .history)) {
                content
                    .navigationDestination(for: Route.self) { RouteView(route: $0) }
                    // Reading from another tab changes history; reload whenever this tab shows.
                    // On iPad a hidden tab never disappears, so selecting it counts as showing.
                    .onChange(of: navigator.tab, initial: true) { _, t in if t == .history { reload() } }
            }
        } else {
            // Pushed onto the source's tab, which already has a stack and the route destination.
            content
                .onAppear {
                    reload()
                    if let sourceId { incognito = Pref.incognitoSources.value().contains(sourceId) }
                }
        }
    }

    private var sourceName: String {
        sourceId.flatMap { sources.installed($0)?.name } ?? "this source"
    }

    private var content: some View {
        let available = downloadedOnly ? entries.filter { downloads.downloadedCount(mangaKey: $0.manga.key) > 0 } : entries
        let shown = search.isEmpty ? available : available.filter { $0.manga.title.localizedCaseInsensitiveContains(search) }
        return List {
            if sourceId != nil {
                Section {
                    Toggle(isOn: Binding(get: { incognito }, set: { setIncognito($0) })) {
                        Label("Incognito for this source", systemImage: "eyeglasses")
                    }
                } footer: {
                    Text("Keep this source's history here only. It won't show in the main History.")
                }
                .themedRows(plain: true)
                if entries.isEmpty {
                    Section {
                        Text("Nothing read from this source yet.").foregroundStyle(.secondary)
                    }
                    .themedRows(plain: true)
                }
            }
            ForEach(DateGrouping.group(shown, by: \.lastRead), id: \.day) { group in
                Section {
                    ForEach(group.items) { entry in
                        HistoryRow(entry: entry, headers: referer(entry.manga), open: { navigator.push(.manga(entry.manga.ref)) }, resume: { resume(entry) }) {
                            target = entry
                            confirmRemove = true
                        }
                    }
                } header: {
                    Text(group.title)
                }
                .themedRows(plain: true)
            }
        }
        .listStyle(.plain)
        .overlay {
            if entries.isEmpty {
                if sourceId == nil {
                    ContentUnavailableView("Nothing read recently", systemImage: "clock.arrow.circlepath", description: Text("Chapters you read show up here."))
                }
            } else if shown.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .navigationTitle("History")
        .searchable(text: $search)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Clear history", systemImage: "trash") { confirmClear = true }
                    .disabled(entries.isEmpty)
            }
        }
        .confirmationDialog("Remove from history?", isPresented: $confirmRemove, titleVisibility: .visible, presenting: target) { entry in
            Button("Remove this chapter", role: .destructive) {
                repo.removeHistory(chapterKey: entry.chapter.key)
                reload()
            }
            Button("Remove all of \(entry.manga.title)", role: .destructive) {
                repo.removeHistory(mangaKey: entry.manga.key)
                reload()
            }
        }
        .confirmationDialog(sourceId == nil ? "Clear all history?" : "Clear \(sourceName) history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear history", role: .destructive) {
                repo.clearHistory(sourceId: sourceId)
                reload()
            }
        } message: {
            Text("Read progress stays as it is.")
        }
        .themedScreen()
        .onChange(of: navigator.reader?.id) { _, open in if open == nil { reload() } }
    }

    private func reload() { entries = repo.history(sourceId: sourceId) }

    private func setIncognito(_ on: Bool) {
        guard let sourceId else { return }
        incognito = on
        var ids = Pref.incognitoSources.value()
        ids.removeAll { $0 == sourceId }
        if on { ids.append(sourceId) }
        Pref.incognitoSources.set(ids)
    }

    /// The same chapter until it is finished, then the next; the last chapter again when none is newer.
    private func resume(_ entry: HistoryEntry) {
        navigator.read(entry.resumeChapter ?? entry.chapter, in: entry.manga)
    }

    private func referer(_ manga: LibraryManga) -> [String: String] {
        sources.installed(manga.sourceId).map { ["Referer": $0.baseUrl + "/"] } ?? [:]
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    let headers: [String: String]
    let open: () -> Void
    let resume: () -> Void
    let remove: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            // A NavigationLink in a List row stretches across the row and adds a chevron.
            Button(action: open) {
                RemoteImage(url: entry.manga.displayCover, headers: headers, maxPixelWidth: 150)
                    .frame(width: 48, height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(entry.manga.title)")
            Button(action: resume) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.manga.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text("\(entry.chapter.name) · \(entry.lastRead.formatted(date: .omitted, time: .shortened))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Resume reading")
            Button(action: remove) {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove from history")
            Button(action: resume) {
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.onPrimary.color)
                    .frame(width: 36, height: 36)
                    .background(palette.primary.color, in: Circle())
            }
            .buttonStyle(PressableCardStyle())
            // The row's text button already resumes; one VoiceOver stop is enough.
            .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
    }
}
