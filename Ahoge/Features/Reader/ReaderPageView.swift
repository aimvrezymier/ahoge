import SwiftUI

/// Width over height of pages already seen, so a page that scrolls back in keeps its height
/// while it reloads and the strip does not jump. Only read and written from views.
enum PageAspect {
    static var known: [String: CGFloat] = [:]
    /// A typical page, until the real one is known.
    static let guess: CGFloat = 0.7
}

struct ReaderPageView: View {
    let page: SourcePage
    let index: Int
    let paged: Bool
    let foreground: Color
    let transform: ImageTransform
    /// The slice of a tall page this view shows (webtoon mode), or nil for the whole page.
    let slice: Int?
    /// The width in pixels a slice is decoded at (webtoon mode).
    let decodeWidth: CGFloat
    let zoom: ZoomOptions
    var onTap: (CGPoint) -> Void = { _ in }
    /// Told the page's untransformed size once known, so wide pages can be split or kept alone.
    var onSize: (CGSize) -> Void = { _ in }
    /// Offered in the long-press menu as "Set as cover"; nil when the title is not in the library.
    var onSetCover: ((UIImage) -> Void)?
    /// Names the page in performance logs: "<chapter name> p<page number>"; empty logs nothing.
    let label: String
    @State private var image: UIImage?
    /// The cache key `image` was loaded for; a new transform loads again.
    @State private var loadedKey: String?
    @State private var failed = false
    @State private var attempt = 0
    @State private var shown: Bool
    @State private var saveError: String?

    init(
        page: SourcePage, index: Int, paged: Bool, foreground: Color,
        transform: ImageTransform = .plain, slice: Int? = nil, decodeWidth: CGFloat = ImageLoader.maxPixelWidth, zoom: ZoomOptions = ZoomOptions(),
        onTap: @escaping (CGPoint) -> Void = { _ in }, onSize: @escaping (CGSize) -> Void = { _ in },
        onSetCover: ((UIImage) -> Void)? = nil, label: String = ""
    ) {
        self.page = page
        self.index = index
        self.paged = paged
        self.foreground = foreground
        self.transform = transform
        self.slice = slice
        self.decodeWidth = decodeWidth
        self.zoom = zoom
        self.onTap = onTap
        self.onSize = onSize
        self.onSetCover = onSetCover
        self.label = label
        // A page already in memory draws on its first frame, without a placeholder or fade.
        let key = Self.cacheKey(page.url, transform: transform, slice: slice, width: decodeWidth)
        let cached = ImageMemoryCache.shared[key]
        _image = State(initialValue: cached)
        _loadedKey = State(initialValue: cached == nil ? nil : key)
        _shown = State(initialValue: cached != nil)
    }

    private var cacheKey: String { Self.cacheKey(page.url, transform: transform, slice: slice, width: decodeWidth) }

    private var logLabel: String? { label.isEmpty ? nil : slice.map { "\(label) s\($0)" } ?? label }

    /// The page's image. The loader stops a download whose page left the reader's window; while this view is
    /// still on screen it asks again.
    private func load() async throws -> UIImage {
        while true {
            do {
                if let slice {
                    return try await ImageLoader.shared.slice(slice, of: page.url, headers: page.headers, maxPixelWidth: decodeWidth, transform: transform, label: logLabel)
                }
                return try await ImageLoader.shared.image(page.url, headers: page.headers, transform: transform, forReader: true, label: logLabel)
            } catch is CancellationError {
                try Task.checkCancellation()
            }
        }
    }

    private static func cacheKey(_ url: String, transform: ImageTransform, slice: Int?, width: CGFloat) -> String {
        slice.map { ImageLoader.sliceKey(url, $0, maxPixelWidth: width, transform: transform) } ?? ImageLoader.cacheKey(url, maxPixelWidth: ImageLoader.maxPixelWidth, transform: transform)
    }

    var body: some View {
        Group {
            if let image {
                Group {
                    if paged {
                        ZoomableImage(image: image, options: zoom, onTap: onTap)
                    } else {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(image.size, contentMode: .fit)
                            .frame(maxWidth: .infinity)
                    }
                }
                .opacity(shown ? 1 : 0)
                .onAppear { withAnimation(.easeOut(duration: 0.2)) { shown = true } }
                .contextMenu { pageMenu(image) }
            } else {
                placeholder
            }
        }
        .alert("Couldn't save page", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
        .task(id: "\(cacheKey)#\(attempt)") {
            let key = cacheKey
            if let size = ImageMemoryCache.shared.size(of: page.url) { onSize(size) }
            guard image == nil || loadedKey != key else { return }
            failed = false
            do {
                let loaded = try await load()
                // Cancelled means the page left the screen while loading: taking the image now would
                // keep it off screen, where `.onDisappear` has already let go.
                guard !Task.isCancelled else { return }
                if loaded.size.height > 0 { PageAspect.known[key] = loaded.size.width / loaded.size.height }
                if let size = ImageMemoryCache.shared.size(of: page.url) { onSize(size) }
                image = loaded
                loadedKey = key
                ShownPages.register(loaded, key: key)
            } catch is CancellationError {
                // Off screen; the task runs again when the page is back.
            } catch {
                failed = true
            }
        }
        // Off screen the view lets go of its image, so the cache's evictions free memory; back on
        // screen it takes it from the cache, or the task above loads it again.
        .onAppear {
            let key = cacheKey
            if let image {
                // Taken from the cache in `init`.
                ShownPages.register(image, key: key)
                return
            }
            if let cached = ImageMemoryCache.shared[key] {
                image = cached
                loadedKey = key
                ShownPages.register(cached, key: key)
            } else {
                shown = false
            }
        }
        .onDisappear {
            if let image, image.size.height > 0 { PageAspect.known[cacheKey] = image.size.width / image.size.height }
            image = nil
            loadedKey = nil
        }
    }

    @ViewBuilder private func pageMenu(_ image: UIImage) -> some View {
        let preview = Image(uiImage: image)
        Button("Save to Photos", systemImage: "square.and.arrow.down") {
            Task {
                do { try await PhotoSaver.save(image) } catch { saveError = error.localizedDescription }
            }
        }
        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.image = image }
        if let onSetCover {
            Button("Set as cover", systemImage: "photo.on.rectangle") { onSetCover(image) }
        }
        ShareLink(item: preview, preview: SharePreview("Page \(index + 1)", image: preview)) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
    }

    @ViewBuilder private var placeholder: some View {
        if paged {
            placeholderContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                // There is no zoom view yet to report taps.
                .onTapGesture { onTap(CGPoint(x: 0.5, y: 0.5)) }
        } else {
            placeholderContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .aspectRatio(PageAspect.known[cacheKey] ?? PageAspect.guess, contentMode: .fit)
        }
    }

    private var placeholderContent: some View {
        VStack(spacing: 14) {
            if failed {
                Image(systemName: "exclamationmark.triangle").font(.title2)
                Text("Couldn't load page \(index + 1)").font(.subheadline)
                Button("Retry") { attempt += 1 }
                    .buttonStyle(.bordered)
                    .tint(foreground)
            } else {
                Text("\(index + 1)").font(.title.weight(.semibold).monospacedDigit())
                ProgressView().tint(foreground)
            }
        }
        .foregroundStyle(foreground.opacity(0.7))
    }
}

/// The card between chapters (Mihon's chapter transition): what was finished and what is next.
struct ReaderTransitionView: View {
    let item: ReaderModel.Item
    let foreground: Color
    let isLoadingNext: Bool
    let error: Error?
    let openPrevious: (ChapterRecord) -> Void
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch item.kind {
            case .start(let previous):
                if let previous {
                    line("Previous", previous.name)
                    line("Current", item.chapter.name)
                    Button { openPrevious(previous) } label: { Label("Read previous chapter", systemImage: "chevron.up") }
                        .buttonStyle(.bordered)
                        .tint(foreground)
                } else {
                    line("Current", item.chapter.name)
                    Text("There's no previous chapter").font(.subheadline).foregroundStyle(foreground.opacity(0.6))
                }
            case .end(let next):
                line("Finished", item.chapter.name)
                if let next {
                    line("Next", next.name)
                    if let error {
                        Text(error.localizedDescription).font(.footnote).foregroundStyle(foreground.opacity(0.6))
                        Button("Retry", action: retry).buttonStyle(.bordered).tint(foreground)
                    } else if isLoadingNext {
                        ProgressView().tint(foreground)
                    }
                } else {
                    Text("There's no next chapter").font(.subheadline).foregroundStyle(foreground.opacity(0.6))
                }
            case .page:
                EmptyView()
            }
        }
        .foregroundStyle(foreground)
        .frame(maxWidth: 420, alignment: .leading)
        .padding(.horizontal, 32)
        .padding(.vertical, 56)
        .frame(maxWidth: .infinity)
    }

    private func line(_ label: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(foreground.opacity(0.55))
            Text(name).font(.headline).lineLimit(3)
        }
    }
}
