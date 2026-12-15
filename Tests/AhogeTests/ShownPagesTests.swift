import XCTest
import UIKit
@testable import Ahoge

@MainActor
final class ShownPagesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ShownPages.reset()
    }

    override func tearDown() {
        ShownPages.reset()
        super.tearDown()
    }

    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
    }

    func testFreedImagesAreNotCounted() {
        var kept: UIImage? = image()
        autoreleasepool {
            ShownPages.register(kept!, key: "test://kept")
            ShownPages.register(image(), key: "test://freed")
        }
        XCTAssertEqual(ShownPages.counts().alive, 1)
        kept = nil
        XCTAssertEqual(ShownPages.counts().alive, 0)
    }

    func testCachedCountsOnlyTheSameImageUnderItsKey() {
        let inCache = image()
        let replaced = image()
        let notCached = image()
        ImageMemoryCache.shared.insert(inCache, for: "test://in-cache")
        ImageMemoryCache.shared.insert(image(), for: "test://replaced")
        defer {
            ImageMemoryCache.shared.remove("test://in-cache")
            ImageMemoryCache.shared.remove("test://replaced")
        }
        ShownPages.register(inCache, key: "test://in-cache")
        ShownPages.register(replaced, key: "test://replaced")
        ShownPages.register(notCached, key: "test://not-cached")

        let counts = ShownPages.counts()
        XCTAssertEqual(counts.alive, 3)
        XCTAssertEqual(counts.cached, 1)
    }

    func testZoomViewsAreCountedWhileAlive() {
        // UIKit and the hash table autorelease the view, so it is freed only once the pool drains.
        autoreleasepool {
            let view = ZoomingImageView()
            XCTAssertEqual(ShownPages.counts().zoomViews, 1)
            withExtendedLifetime(view) {}
        }
        XCTAssertEqual(ShownPages.counts().zoomViews, 0)
    }
}
