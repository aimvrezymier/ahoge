import UIKit
import ImageIO

/// Decoded images by URL. Thread-safe, so views can read a hit synchronously while laying out
/// and show a cached page on their first frame instead of a placeholder.
final class ImageMemoryCache: @unchecked Sendable {
    static let shared = ImageMemoryCache()

    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.totalCostLimit = 96 << 20
        // Decoded pages can be decoded again from the disk cache, so they go first when iOS needs memory.
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [cache] _ in
            cache.removeAllObjects()
        }
    }

    var costLimit: Int { cache.totalCostLimit }

    subscript(url: String) -> UIImage? { cache.object(forKey: url as NSString) }

    func insert(_ image: UIImage, for url: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        cache.setObject(image, forKey: url as NSString, cost: cost)
    }

    func remove(_ url: String) { cache.removeObject(forKey: url as NSString) }

    func removeAll() { cache.removeAllObjects() }

    /// Untransformed sizes by plain cache key, kept after the image itself is gone (a transformed
    /// page does not keep its plain copy), so wide pages are still recognised.
    private var sizes: [String: CGSize] = [:]
    private let sizesLock = NSLock()

    func size(of url: String) -> CGSize? {
        sizesLock.lock()
        defer { sizesLock.unlock() }
        return sizes[url]
    }

    func recordSize(_ size: CGSize, for url: String) {
        sizesLock.lock()
        defer { sizesLock.unlock() }
        sizes[url] = size
    }
}

/// Decodes running right now, readable from any thread (the reader's hitch entries).
final class DecodeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var running = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    func begin() {
        lock.lock()
        defer { lock.unlock() }
        running += 1
    }

    func end() {
        lock.lock()
        defer { lock.unlock() }
        running -= 1
    }
}

/// Loads images with per-request headers (Referer), memory and disk cached, de-duplicated.
actor ImageLoader {
    static let shared = ImageLoader()

    /// Wider images are scaled down while decoding: a phone or tablet never shows more pixels than
    /// this across, and a full-size webtoon strip costs tens of megabytes of memory.
    nonisolated static let maxPixelWidth: CGFloat = 2048
    /// No decoded page is longer than this, so one costs at most 2048 × 4096 × 4 B = 32 MiB.
    nonisolated static let maxPixelLength: CGFloat = 4096

    /// A decode running now and the page it is for.
    private struct Decode<Output: Sendable> {
        let url: String
        let task: Task<Output, Error>
    }

    private let session: URLSession
    private var inFlight: [String: Decode<UIImage>] = [:]
    /// Tall pages being cut into slices, by page key; every slice of a page shares one decode.
    private var slicing: [String: Decode<[UIImage]>] = [:]
    /// Decodes started per cache key, for the "#n" in performance logs (never logged itself).
    private var decodeCounts: [String: Int] = [:]
    /// Decodes running right now, readable from any thread.
    nonisolated static let decodes = DecodeCounter()

    /// A byte store entry for each downloaded page of the window.
    private var byteStore: [String: Data] = [:]
    private var byteStoreSize = 0
    private let byteStoreLimit: Int
    /// Downloads running now, by URL, shared by every caller of that URL.
    private var downloads: [String: Task<Data, Error>] = [:]
    /// Callers outside the reader (covers) waiting for a URL; a download they wait for is never cancelled.
    private var outsideCallers: [String: Int] = [:]
    /// The pages the reader keeps, each with its place from the current page outwards, and the reader that set them.
    private var windowRanks: [String: Int] = [:]
    private var windowOwner: UUID?
    /// Pages of the window downloaded since they entered it, also those whose bytes did not fit the store.
    private var fetched: Set<String> = []
    /// Memory-cache keys inserted for a page URL (plain, transformed and slices), dropped when it leaves the window.
    private var decodedKeys: [String: Set<String>] = [:]

    /// `protocolClasses` lets tests answer requests themselves, `byteStoreLimit` lets them fill the store.
    init(protocolClasses: [AnyClass] = [], byteStoreLimit: Int = 64 << 20) {
        self.byteStoreLimit = byteStoreLimit
        let config = URLSessionConfiguration.default
        if !protocolClasses.isEmpty { config.protocolClasses = protocolClasses }
        let urlCache = URLCache(memoryCapacity: Self.urlCacheMemory, diskCapacity: 500 << 20)
        config.urlCache = urlCache
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpCookieStorage = .shared
        session = URLSession(configuration: config)
        // Empties the memory copy only; the disk cache stays.
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in
            urlCache.memoryCapacity = 0
            urlCache.memoryCapacity = Self.urlCacheMemory
            Task { await self?.dropStoredBytes() }
        }
    }

    /// A memory warning: the window's bytes go, and the decoded copies with them (the cache is emptied too).
    private func dropStoredBytes() {
        byteStore.removeAll()
        byteStoreSize = 0
        fetched.removeAll()
        decodedKeys.removeAll()
    }

    /// The pages to keep, from the current one outwards. Pages that leave the window lose their bytes and
    /// their decoded copies, and their downloads stop.
    func setPageWindow(_ urls: [String], owner: UUID) {
        windowOwner = owner
        windowRanks = Dictionary(urls.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        trimToWindow()
    }

    /// Whether `owner` set the current window and `url` is in it.
    func isInWindow(_ url: String, owner: UUID) -> Bool { windowOwner == owner && windowRanks[url] != nil }

    /// Empties the window, unless another reader has set it since.
    func clearPageWindow(owner: UUID) {
        guard windowOwner == owner else { return }
        windowOwner = nil
        windowRanks = [:]
        trimToWindow()
    }

    private func trimToWindow() {
        for url in Array(byteStore.keys) where windowRanks[url] == nil { dropBytes(of: url) }
        for url in Array(decodedKeys.keys) where windowRanks[url] == nil { dropDecoded(of: url) }
        fetched = fetched.filter { windowRanks[$0] != nil }
        for url in Array(downloads.keys) where windowRanks[url] == nil && outsideCallers[url] == nil {
            downloads.removeValue(forKey: url)?.cancel()
            // Decodes waiting for it fail with it: a caller asking again must not join them.
            inFlight = inFlight.filter { $0.value.url != url }
            slicing = slicing.filter { $0.value.url != url }
        }
    }

    private func dropBytes(of url: String) {
        if let data = byteStore.removeValue(forKey: url) { byteStoreSize -= data.count }
    }

    private func dropDecoded(of url: String) {
        for key in decodedKeys.removeValue(forKey: url) ?? [] { ImageMemoryCache.shared.remove(key) }
    }

    /// Notes that `key` holds a decoded copy of the page `url`. Once a reader has set a window, a page
    /// outside it (it was passed while decoding) is dropped at once; the view that asked holds its own image.
    private func record(_ key: String, for url: String) {
        decodedKeys[url, default: []].insert(key)
        if windowOwner != nil, windowRanks[url] == nil { dropDecoded(of: url) }
    }

    /// Keeps `data` of a downloaded page while it is in the window and the store stays within its limit.
    /// In a full store the pages farthest from the current one make room, if they are farther than this one.
    private func store(_ data: Data, for url: String) {
        guard let rank = windowRanks[url], byteStore[url] == nil,
              let scheme = URL(string: url)?.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        var excess = byteStoreSize + data.count - byteStoreLimit
        var leaving: [String] = []
        for (other, otherRank) in byteStore.keys.map({ ($0, windowRanks[$0] ?? .max) }).sorted(by: { $0.1 > $1.1 }) {
            guard excess > 0, otherRank > rank else { break }
            leaving.append(other)
            excess -= byteStore[other]?.count ?? 0
        }
        guard excess <= 0 else { return }
        for other in leaving { dropBytes(of: other) }
        byteStore[url] = data
        byteStoreSize += data.count
    }

    /// The page's bytes: from the store, from a download of the same URL already running (awaiting it
    /// raises its priority to ours), or from a new download. Downloaded (file) pages are read, never stored.
    /// Throws `CancellationError` only when the page left the window while it downloaded.
    private func bytes(_ url: String, headers: [String: String], priority: TaskPriority) async throws -> Data {
        if let stored = byteStore[url] { return stored }
        guard URL(string: url)?.isFileURL != true else {
            return try await Self.data(url, headers: headers, session: session)
        }
        if let running = downloads[url] { return try await Self.value(of: running) }
        let session = session
        let task = Task.detached(priority: priority) { try await Self.data(url, headers: headers, session: session) }
        downloads[url] = task
        // After a cancel, the URL may already have a new download.
        defer { if downloads[url] == task { downloads[url] = nil } }
        let data = try await Self.value(of: task)
        // The window may have moved while it downloaded.
        if windowRanks[url] != nil { fetched.insert(url) }
        store(data, for: url)
        return data
    }

    private nonisolated static func value(of download: Task<Data, Error>) async throws -> Data {
        do {
            return try await download.value
        } catch {
            if download.isCancelled { throw CancellationError() }
            throw error
        }
    }

    /// Downloads a page without decoding it and returns its size, recorded as `image` does. A page already
    /// downloaded in this window is not requested again, and a file of known size is not read.
    func preload(_ url: String, headers: [String: String] = [:], label: String? = nil) async throws -> CGSize? {
        let known = ImageMemoryCache.shared.size(of: url)
        if fetched.contains(url) || (known != nil && URL(string: url)?.isFileURL == true) { return known }
        let clock = ContinuousClock()
        let t0 = clock.now
        let data = try await bytes(url, headers: headers, priority: .utility)
        let size = Self.pixelSize(data, maxPixelWidth: Self.maxPixelWidth)
        if let size { ImageMemoryCache.shared.recordSize(size, for: url) }
        if let label { PerfLog.shared.log("load", "preload \(label) fetch \(PerfLog.ms(clock.now - t0)) ms") }
        return size
    }

    private nonisolated static let urlCacheMemory = 8 << 20

    /// The memory-cache key: the URL for full-size pages (so the reader can read hits by URL),
    /// the URL plus the width for smaller decodes such as covers, plus the reader's transform if any.
    nonisolated static func cacheKey(_ url: String, maxPixelWidth: CGFloat, transform: ImageTransform = .plain) -> String {
        (maxPixelWidth >= Self.maxPixelWidth ? url : "\(url)#w\(Int(maxPixelWidth))") + transform.cacheSuffix
    }

    /// `forReader` marks a reader page, whose download stops (throwing `CancellationError`) when the page
    /// leaves the window; anything else, such as a cover, always finishes.
    func image(_ url: String, headers: [String: String] = [:], maxPixelWidth: CGFloat = ImageLoader.maxPixelWidth, transform: ImageTransform = .plain, priority: TaskPriority = .userInitiated, forReader: Bool = false, label: String? = nil) async throws -> UIImage {
        let key = Self.cacheKey(url, maxPixelWidth: maxPixelWidth, transform: transform)
        if let hit = ImageMemoryCache.shared[key] {
            if let label { PerfLog.shared.log("load", "hit \(label)") }
            return hit
        }
        if !forReader { outsideCallers[url, default: 0] += 1 }
        defer {
            if !forReader, let count = outsideCallers[url] { outsideCallers[url] = count > 1 ? count - 1 : nil }
        }
        // Awaiting a running low-priority prefetch raises its priority to ours.
        if let running = inFlight[key] {
            if let label { PerfLog.shared.log("load", "join \(label)") }
            return try await running.task.value
        }
        guard transform.isIdentity else {
            // The plain page is fetched once (callers asking at the same time share it); each transform
            // of it is made off the actor. Only the transformed copy stays in memory.
            let plainKey = Self.cacheKey(url, maxPixelWidth: maxPixelWidth)
            let base = try await image(url, headers: headers, maxPixelWidth: maxPixelWidth, priority: priority, forReader: forReader, label: label)
            if let hit = ImageMemoryCache.shared[key] { return hit }
            if let running = inFlight[key] { return try await running.task.value }
            let made = try await run(Task.detached(priority: priority) { () throws -> UIImage in transform.apply(to: base) }, key: key, url: url, tracked: maxPixelWidth >= Self.maxPixelWidth)
            ImageMemoryCache.shared.remove(plainKey)
            return made
        }
        let n = (decodeCounts[key] ?? 0) + 1
        decodeCounts[key] = n
        let task = Task.detached(priority: priority) { () throws -> UIImage in
            Self.decodes.begin()
            defer { Self.decodes.end() }
            do {
                let clock = ContinuousClock()
                let t0 = clock.now
                let data = try await self.bytes(url, headers: headers, priority: priority)
                let t1 = clock.now
                guard let image = Self.decode(data, maxPixelWidth: maxPixelWidth) else { throw URLError(.cannotDecodeContentData) }
                // Before the length limit, so a tall strip is still known to be one.
                if let size = Self.pixelSize(data, maxPixelWidth: maxPixelWidth) { ImageMemoryCache.shared.recordSize(size, for: key) }
                let t2 = clock.now
                if let label {
                    PerfLog.shared.log("load", "decode \(label) #\(n) fetch \(PerfLog.ms(t1 - t0)) ms decode \(PerfLog.ms(t2 - t1)) ms running \(Self.decodes.count)")
                }
                return image
            } catch {
                if let label { PerfLog.shared.log("load", "decode failed \(label) #\(n)") }
                throw error
            }
        }
        return try await run(task, key: key, url: url, tracked: maxPixelWidth >= Self.maxPixelWidth)
    }

    /// The cache key of slice `index` of a tall page (see `slices`).
    nonisolated static func sliceKey(_ url: String, _ index: Int, maxPixelWidth: CGFloat = ImageLoader.maxPixelWidth, transform: ImageTransform = .plain) -> String {
        cacheKey(url, maxPixelWidth: maxPixelWidth, transform: transform) + "#s\(index)"
    }

    /// Slice `index` of a tall webtoon page. The page is decoded once for all its slices, each cached
    /// under its own key; the whole strip is not kept. The page's size is recorded at the full
    /// width limit, as `image` does, whatever width the slices are decoded at. Only the reader shows
    /// slices, so the download stops as for `image` with `forReader`.
    func slice(_ index: Int, of url: String, headers: [String: String] = [:], maxPixelWidth: CGFloat = ImageLoader.maxPixelWidth, transform: ImageTransform = .plain, priority: TaskPriority = .userInitiated, label: String? = nil) async throws -> UIImage {
        let key = Self.sliceKey(url, index, maxPixelWidth: maxPixelWidth, transform: transform)
        if let hit = ImageMemoryCache.shared[key] {
            if let label { PerfLog.shared.log("load", "hit \(label)") }
            return hit
        }
        let pageKey = Self.cacheKey(url, maxPixelWidth: maxPixelWidth, transform: transform)
        let slices: [UIImage]
        if let running = slicing[pageKey] {
            if let label { PerfLog.shared.log("load", "join \(label)") }
            slices = try await running.task.value
        } else {
            let n = (decodeCounts[pageKey] ?? 0) + 1
            decodeCounts[pageKey] = n
            let task = Task.detached(priority: priority) { () throws -> [UIImage] in
                Self.decodes.begin()
                defer { Self.decodes.end() }
                do {
                    let clock = ContinuousClock()
                    let t0 = clock.now
                    let data = try await self.bytes(url, headers: headers, priority: priority)
                    let t1 = clock.now
                    let pieces = Self.slices(data, maxPixelWidth: maxPixelWidth, transform: transform)
                    guard !pieces.isEmpty else { throw URLError(.cannotDecodeContentData) }
                    if let size = Self.pixelSize(data, maxPixelWidth: Self.maxPixelWidth) { ImageMemoryCache.shared.recordSize(size, for: url) }
                    let t2 = clock.now
                    if let label {
                        PerfLog.shared.log("load", "decode \(label) #\(n) fetch \(PerfLog.ms(t1 - t0)) ms decode \(PerfLog.ms(t2 - t1)) ms running \(Self.decodes.count)")
                    }
                    return pieces
                } catch {
                    if let label { PerfLog.shared.log("load", "decode failed \(label) #\(n)") }
                    throw error
                }
            }
            slicing[pageKey] = Decode(url: url, task: task)
            defer { if slicing[pageKey]?.task == task { slicing[pageKey] = nil } }
            slices = try await task.value
            for (number, slice) in slices.enumerated() {
                let sliceKey = Self.sliceKey(url, number, maxPixelWidth: maxPixelWidth, transform: transform)
                ImageMemoryCache.shared.insert(slice, for: sliceKey)
                record(sliceKey, for: url)
            }
        }
        guard slices.indices.contains(index) else { throw URLError(.cannotDecodeContentData) }
        return slices[index]
    }

    /// One download or file read of the image bytes (the actor method `bytes` shares and stores them).
    private nonisolated static func data(_ url: String, headers: [String: String], session: URLSession) async throws -> Data {
        guard let target = URL(string: url) else { throw URLError(.badURL) }
        if target.isFileURL { return try Data(contentsOf: target) }
        var request = URLRequest(url: target)
        request.setValue(HTTPClient.defaultUserAgent, forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    /// Shares `task` with other callers of `key` while it runs, then caches what it made. A full-width
    /// copy (`tracked`) is noted for its page `url`, so it goes when the page leaves the window.
    private func run(_ task: Task<UIImage, Error>, key: String, url: String, tracked: Bool) async throws -> UIImage {
        inFlight[key] = Decode(url: url, task: task)
        defer { if inFlight[key]?.task == task { inFlight[key] = nil } }
        let image = try await task.value
        ImageMemoryCache.shared.insert(image, for: key)
        if tracked { record(key, for: url) }
        return image
    }

    /// Bytes the image cache holds on disk.
    func diskUsage() -> Int { session.configuration.urlCache?.currentDiskUsage ?? 0 }

    func clear() {
        dropStoredBytes()
        ImageMemoryCache.shared.removeAll()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    /// Decodes off the main thread, straight to at most `maxPixelWidth` across and `maxPixelLength`
    /// on the longer side: ImageIO never holds the full-size bitmap, so a 4000 px cover costs what a
    /// 360 px one does.
    nonisolated static func decode(_ data: Data, maxPixelWidth: CGFloat, maxPixelLength: CGFloat = ImageLoader.maxPixelLength) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let size = pixelSize(of: source)
        // A turned image takes the thumbnail path below, which draws it upright; UIImage(data:) would only tag it.
        if let size, size.width <= maxPixelWidth, max(size.width, size.height) <= maxPixelLength, orientation(of: source) == 1 {
            guard let image = UIImage(data: data) else { return nil }
            return image.preparingForDisplay() ?? image
        }
        // The thumbnail limit applies to the longer side. Unknown dimensions stay capped at the width limit.
        let longest = size.map { min(max($0.width, $0.height) * min(1, maxPixelWidth / $0.width), maxPixelLength).rounded() } ?? maxPixelWidth
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longest,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// The size `data` decodes to at most `maxPixelWidth` across, before the length limit; nil when unknown.
    nonisolated static func pixelSize(_ data: Data, maxPixelWidth: CGFloat) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0, let size = pixelSize(of: source) else { return nil }
        let scale = min(1, maxPixelWidth / size.width)
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    /// The image's EXIF orientation, 1 (upright) when absent.
    private nonisolated static func orientation(of source: CGImageSource) -> Int {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    }

    /// The image's pixel size as shown (after its orientation); nil when unknown.
    private nonisolated static func pixelSize(of source: CGImageSource) -> CGSize? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        var width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        var height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        // The pixel size is before rotation, the thumbnail after it: orientations 5-8 turn the image.
        if let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue, orientation >= 5 {
            swap(&width, &height)
        }
        return width > 0 && height > 0 ? CGSize(width: width, height: height) : nil
    }

    /// A tall webtoon page at most `maxPixelWidth` across, cut top to bottom into slices at most
    /// `maxPixelLength` tall, each its own bitmap so the cache can drop them one at a time. The full
    /// strip exists only while it is cut.
    nonisolated static func slices(_ data: Data, maxPixelWidth: CGFloat, transform: ImageTransform = .plain) -> [UIImage] {
        guard let strip = decode(data, maxPixelWidth: maxPixelWidth, maxPixelLength: .infinity)?.cgImage else { return [] }
        var columns = CGRect(x: 0, y: 0, width: strip.width, height: strip.height)
        // Borders are trimmed at the sides only and across the whole strip, so slices line up and
        // the strip keeps the height its slices were counted from.
        if transform.cropBorders {
            let content = PageGeometry.contentRect(of: strip)
            columns.origin.x = content.minX
            columns.size.width = content.width
        }
        var rest = transform
        rest.cropBorders = false
        let rows = Int(maxPixelLength)
        // A strip that is already one slice is not copied.
        if !transform.cropBorders, strip.height <= rows { return [rest.apply(to: UIImage(cgImage: strip))] }
        var slices: [UIImage] = []
        for top in stride(from: 0, to: strip.height, by: rows) {
            let rect = CGRect(x: columns.minX, y: CGFloat(top), width: columns.width, height: CGFloat(min(rows, strip.height - top)))
            guard let piece = strip.cropping(to: rect), let copy = ownBitmap(piece) else { return [] }
            slices.append(rest.apply(to: UIImage(cgImage: copy)))
        }
        return slices
    }

    /// `image` drawn into a bitmap of its own; a cropped `CGImage` keeps its whole source alive.
    private nonisolated static func ownBitmap(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}
