import UIKit
import XCTest
@testable import Ahoge

final class ImageLoaderTests: XCTestCase {
    private func png(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return image.pngData()!
    }

    /// A JPEG of `width` × `height` raw pixels carrying EXIF `orientation`.
    private func jpeg(width: Int, height: Int, orientation: Int) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let cgImage = try XCTUnwrap(image.cgImage)
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cgImage, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testRotatedPageDecodesUpright() throws {
        let image = try XCTUnwrap(ImageLoader.decode(jpeg(width: 100, height: 200, orientation: 6), maxPixelWidth: 2048))
        XCTAssertEqual(image.imageOrientation, .up)
        XCTAssertEqual(image.cgImage?.width, 200)
        XCTAssertEqual(image.cgImage?.height, 100)
    }

    func testRotatedPageSlicesAreUpright() throws {
        let slices = ImageLoader.slices(try jpeg(width: 100, height: 200, orientation: 6), maxPixelWidth: 2048)
        XCTAssertEqual(slices.count, 1)
        XCTAssertEqual(slices.first?.cgImage?.width, 200)
        XCTAssertEqual(slices.first?.cgImage?.height, 100)
    }

    func testRotatedPageSizeIsAsShown() throws {
        XCTAssertEqual(ImageLoader.pixelSize(try jpeg(width: 100, height: 200, orientation: 6), maxPixelWidth: 2048), CGSize(width: 200, height: 100))
    }

    func testWideImageIsDecodedAtTheLimit() throws {
        let image = try XCTUnwrap(ImageLoader.decode(png(width: 3000, height: 1000), maxPixelWidth: 600))
        XCTAssertEqual(image.cgImage?.width, 600)
        XCTAssertEqual(image.cgImage?.height, 200)
    }

    func testTallStripIsCappedAt4096PixelsLong() throws {
        let image = try XCTUnwrap(ImageLoader.decode(png(width: 800, height: 20000), maxPixelWidth: 2048))
        XCTAssertEqual(image.cgImage?.height, 4096)
    }

    func testTallStripSlicesAre4096PixelsLongAtMost() throws {
        let slices = ImageLoader.slices(png(width: 800, height: 20000), maxPixelWidth: 2048)
        XCTAssertEqual(slices.map { $0.cgImage?.width }, [800, 800, 800, 800, 800])
        XCTAssertEqual(slices.map { $0.cgImage?.height }, [4096, 4096, 4096, 4096, 3616])
    }

    func testHugeStripSlicesKeepTheWidthLimit() throws {
        let slices = autoreleasepool { ImageLoader.slices(png(width: 4000, height: 60000), maxPixelWidth: 2048) }
        XCTAssertEqual(slices.count, 8)
        for slice in slices {
            XCTAssertLessThanOrEqual(slice.cgImage?.width ?? .max, 2048)
            XCTAssertLessThanOrEqual(slice.cgImage?.height ?? .max, 4096)
        }
    }

    func testSmallImageIsNotScaled() throws {
        let image = try XCTUnwrap(ImageLoader.decode(png(width: 300, height: 450), maxPixelWidth: 600))
        XCTAssertEqual(image.cgImage?.width, 300)
    }

    func testCacheKeys() {
        XCTAssertEqual(ImageLoader.cacheKey("https://x/p.jpg", maxPixelWidth: ImageLoader.maxPixelWidth), "https://x/p.jpg")
        XCTAssertEqual(ImageLoader.cacheKey("https://x/p.jpg", maxPixelWidth: 360), "https://x/p.jpg#w360")
    }

    func testDecodedCacheHoldsAtMost96MiB() {
        XCTAssertEqual(ImageMemoryCache.shared.costLimit, 96 << 20)
    }

    func testMemoryWarningEmptiesTheDecodedCache() throws {
        let key = "test://memory-warning/\(UUID().uuidString)"
        ImageMemoryCache.shared.insert(try XCTUnwrap(UIImage(data: png(width: 10, height: 10))), for: key)
        XCTAssertNotNil(ImageMemoryCache.shared[key])
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertNil(ImageMemoryCache.shared[key])
    }

    func testTransformedPageKeepsOnlyTheTransformedCopyAndTheSize() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try png(width: 300, height: 450).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let url = file.absoluteString
        let transform = ImageTransform(grayscale: true)
        _ = try await ImageLoader.shared.image(url, transform: transform)
        XCTAssertNotNil(ImageMemoryCache.shared[ImageLoader.cacheKey(url, maxPixelWidth: ImageLoader.maxPixelWidth, transform: transform)])
        XCTAssertNil(ImageMemoryCache.shared[url])
        XCTAssertEqual(ImageMemoryCache.shared.size(of: url), CGSize(width: 300, height: 450))
    }

    func testSliceKeyKeepsTodaysKeyAtTheLimitAndChangesWithWidth() {
        let url = "https://x/p.jpg"
        let today = ImageLoader.cacheKey(url, maxPixelWidth: 2048) + "#s0"
        XCTAssertEqual(ImageLoader.sliceKey(url, 0), today)
        XCTAssertNotEqual(ImageLoader.sliceKey(url, 0, maxPixelWidth: 1179), today)
    }

    func testSliceDecodesAtTheGivenWidthAndCachesTheRest() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try png(width: 800, height: 20000).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let url = file.absoluteString
        let first = try await ImageLoader.shared.slice(0, of: url, maxPixelWidth: 400)
        XCTAssertEqual(first.cgImage?.width, 400)
        XCTAssertLessThanOrEqual(first.cgImage?.height ?? .max, 4096)
        XCTAssertEqual(ImageMemoryCache.shared.size(of: url), CGSize(width: 800, height: 20000))
        // At 400 wide the strip is 400 × 10000: three slices (4096, 4096, 1808).
        for index in 1..<3 {
            XCTAssertNotNil(ImageMemoryCache.shared[ImageLoader.sliceKey(url, index, maxPixelWidth: 400)])
        }
        XCTAssertNil(ImageMemoryCache.shared[ImageLoader.sliceKey(url, 3, maxPixelWidth: 400)])
    }

    func testShortPageIsOneSlice() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try png(width: 800, height: 1000).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let url = file.absoluteString
        let only = try await ImageLoader.shared.slice(0, of: url, maxPixelWidth: 400)
        XCTAssertEqual(only.cgImage?.width, 400)
        XCTAssertEqual(only.cgImage?.height, 500)
        do {
            _ = try await ImageLoader.shared.slice(1, of: url, maxPixelWidth: 400)
            XCTFail("there is no second slice")
        } catch {
            XCTAssertEqual(error as? URLError, URLError(.cannotDecodeContentData))
        }
    }

    func testGarbageIsNil() {
        XCTAssertNil(ImageLoader.decode(Data("not an image".utf8), maxPixelWidth: 600))
    }

    // MARK: Page window

    /// Answers every https://page.test request with a small PNG after a short wait, and counts them.
    private final class PageStub: URLProtocol {
        private static let lock = NSLock()
        nonisolated(unsafe) private static var counts: [String: Int] = [:]
        nonisolated(unsafe) static var body = Data()
        private var stopped = false

        static func requests(_ url: String) -> Int {
            lock.lock()
            defer { lock.unlock() }
            return counts[url] ?? 0
        }

        override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "page.test" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url else { return }
            Self.lock.lock()
            Self.counts[url.absoluteString, default: 0] += 1
            Self.lock.unlock()
            // Long enough for two callers to overlap; no-store, so the URL cache never answers.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [self] in
                Self.lock.lock()
                let stopped = stopped
                Self.lock.unlock()
                guard !stopped else { return }
                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Cache-Control": "no-store", "Content-Type": "image/png"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Self.body)
                client?.urlProtocolDidFinishLoading(self)
            }
        }

        override func stopLoading() {
            Self.lock.lock()
            stopped = true
            Self.lock.unlock()
        }
    }

    private func pageLoader() -> (loader: ImageLoader, url: String) {
        PageStub.body = png(width: 40, height: 60)
        return (ImageLoader(protocolClasses: [PageStub.self]), pageURL())
    }

    private func pageURL() -> String { "https://page.test/\(UUID().uuidString).png" }

    private func waitForRequest(_ url: String, count: Int = 1) async throws {
        for _ in 0..<400 {
            if PageStub.requests(url) >= count { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("no request for \(url)")
    }

    private func assertCancelled(_ task: Task<some Sendable, Error>, line: UInt = #line) async {
        do {
            _ = try await task.value
            XCTFail("the download finished", line: line)
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)", line: line)
        }
    }

    func testADownloadThatLeavesTheWindowIsCancelledAndOneThatStaysIsNot() async throws {
        let (loader, passed) = pageLoader()
        let stays = pageURL()
        let owner = UUID()
        await loader.setPageWindow([passed, stays], owner: owner)
        let passedTask = Task { try await loader.preload(passed) }
        let staysTask = Task { try await loader.preload(stays) }
        try await waitForRequest(passed)
        try await waitForRequest(stays)
        await loader.setPageWindow([stays], owner: owner)
        await assertCancelled(passedTask)
        let size = try await staysTask.value
        XCTAssertEqual(size, CGSize(width: 40, height: 60))
    }

    func testAPageCancelledWhileDecodingLoadsWhenAskedAgain() async throws {
        let (loader, url) = pageLoader()
        let owner = UUID()
        await loader.setPageWindow([url], owner: owner)
        let first = Task { try await loader.image(url, forReader: true) }
        try await waitForRequest(url)
        await loader.setPageWindow([], owner: owner)
        // At once, before the stopped load has cleaned up.
        let again = try await loader.image(url, forReader: true)
        XCTAssertEqual(again.cgImage?.width, 40)
        await assertCancelled(first)
        XCTAssertEqual(PageStub.requests(url), 2)
        ImageMemoryCache.shared.remove(url)
    }

    func testACoverIsNotCancelled() async throws {
        let (loader, cover) = pageLoader()
        let shared = pageURL()
        let owner = UUID()
        await loader.setPageWindow([shared], owner: owner)
        let coverTask = Task { try await loader.image(cover, maxPixelWidth: 360) }
        // The same image as a page and as a cover.
        let pageTask = Task { try await loader.preload(shared) }
        try await waitForRequest(cover)
        try await waitForRequest(shared)
        let sharedCover = Task { try await loader.image(shared, maxPixelWidth: 360) }
        try await Task.sleep(nanoseconds: 50_000_000)
        await loader.setPageWindow([], owner: owner)
        let image = try await coverTask.value
        XCTAssertEqual(image.cgImage?.width, 40)
        let sharedImage = try await sharedCover.value
        XCTAssertEqual(sharedImage.cgImage?.width, 40)
        _ = try await pageTask.value
        XCTAssertEqual(PageStub.requests(cover), 1)
        XCTAssertEqual(PageStub.requests(shared), 1)
    }

    func testAPageThatDoesNotFitTheStoreIsRequestedOnceWhileItStays() async throws {
        PageStub.body = png(width: 40, height: 60)
        let loader = ImageLoader(protocolClasses: [PageStub.self], byteStoreLimit: 1)
        let url = pageURL()
        let owner = UUID()
        await loader.setPageWindow([url], owner: owner)
        _ = try await loader.preload(url)
        await loader.setPageWindow([pageURL(), url], owner: owner)
        let size = try await loader.preload(url)
        XCTAssertEqual(size, CGSize(width: 40, height: 60))
        XCTAssertEqual(PageStub.requests(url), 1)
        // Back after leaving, it is requested again.
        await loader.setPageWindow([], owner: owner)
        await loader.setPageWindow([url], owner: owner)
        _ = try await loader.preload(url)
        XCTAssertEqual(PageStub.requests(url), 2)
    }

    func testANearerPageReplacesTheFarthestInAFullStore() async throws {
        PageStub.body = png(width: 40, height: 60)
        let loader = ImageLoader(protocolClasses: [PageStub.self], byteStoreLimit: PageStub.body.count * 2)
        let (near, middle, far, farthest) = (pageURL(), pageURL(), pageURL(), pageURL())
        await loader.setPageWindow([near, middle, far, farthest], owner: UUID())
        for url in [middle, far, near, farthest] { _ = try await loader.preload(url) }
        // `near` took the place of `far`; `farthest` found no page farther than itself.
        for url in [near, middle, far, farthest] { _ = try await loader.image(url) }
        XCTAssertEqual([near, middle, far, farthest].map(PageStub.requests), [1, 1, 2, 2])
        for url in [near, middle, far, farthest] { ImageMemoryCache.shared.remove(url) }
    }

    func testAFileOfKnownSizeIsNotReadAgain() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        try png(width: 40, height: 60).write(to: file)
        let url = file.absoluteString
        let first = try await ImageLoader.shared.preload(url)
        XCTAssertEqual(first, CGSize(width: 40, height: 60))
        try FileManager.default.removeItem(at: file)
        let again = try await ImageLoader.shared.preload(url)
        XCTAssertEqual(again, first)
    }

    func testTwoCallersOfOnePageMakeOneDownload() async throws {
        let (loader, url) = pageLoader()
        async let size = loader.preload(url)
        async let image = loader.image(url)
        let (preloaded, decoded) = try await (size, image)
        XCTAssertEqual(preloaded, CGSize(width: 40, height: 60))
        XCTAssertEqual(decoded.cgImage?.width, 40)
        XCTAssertEqual(PageStub.requests(url), 1)
        ImageMemoryCache.shared.remove(url)
    }

    func testAPreloadedPageDecodesWithoutASecondDownload() async throws {
        let (loader, url) = pageLoader()
        await loader.setPageWindow([url], owner: UUID())
        let size = try await loader.preload(url)
        XCTAssertEqual(size, CGSize(width: 40, height: 60))
        XCTAssertEqual(ImageMemoryCache.shared.size(of: url), CGSize(width: 40, height: 60))
        XCTAssertNil(ImageMemoryCache.shared[url])
        let image = try await loader.image(url)
        XCTAssertEqual(image.cgImage?.width, 40)
        XCTAssertEqual(PageStub.requests(url), 1)
        ImageMemoryCache.shared.remove(url)
    }

    func testAPageOutsideTheWindowIsNotKept() async throws {
        let (loader, url) = pageLoader()
        await loader.setPageWindow([], owner: UUID())
        _ = try await loader.preload(url)
        ImageMemoryCache.shared.remove(url)
        _ = try await loader.image(url)
        XCTAssertEqual(PageStub.requests(url), 2)
        ImageMemoryCache.shared.remove(url)
    }

    func testAPageLeavingTheWindowLosesItsBytesAndDecodedCopies() async throws {
        let (loader, url) = pageLoader()
        let owner = UUID()
        await loader.setPageWindow([url], owner: owner)
        _ = try await loader.preload(url)
        _ = try await loader.image(url)
        XCTAssertNotNil(ImageMemoryCache.shared[url])
        XCTAssertEqual(PageStub.requests(url), 1)
        await loader.setPageWindow(["https://page.test/other.png"], owner: owner)
        XCTAssertNil(ImageMemoryCache.shared[url])
        _ = try await loader.image(url)
        XCTAssertEqual(PageStub.requests(url), 2)
        ImageMemoryCache.shared.remove(url)
    }

    func testAnotherOwnersWindowIsNotCleared() async throws {
        let (loader, url) = pageLoader()
        let first = UUID()
        let second = UUID()
        await loader.setPageWindow([url], owner: first)
        await loader.setPageWindow([url], owner: second)
        _ = try await loader.preload(url)
        await loader.clearPageWindow(owner: first)
        let image = try await loader.image(url)
        XCTAssertEqual(image.cgImage?.width, 40)
        XCTAssertEqual(PageStub.requests(url), 1)
        await loader.clearPageWindow(owner: second)
        XCTAssertNil(ImageMemoryCache.shared[url])
        _ = try await loader.image(url)
        XCTAssertEqual(PageStub.requests(url), 2)
        ImageMemoryCache.shared.remove(url)
    }
}
