import XCTest
@testable import Ahoge

@MainActor
final class TitleRefreshTests: XCTestCase {
    private let ref = MangaRef(sourceId: SourceFixture.sourceId, url: "/m", title: "From listing", cover: "")

    private func refresher(_ repo: LibraryRepository, script: String) throws -> TitleRefresh {
        TitleRefresh(repo: repo, sources: SourceManager(extensions: try SourceFixture.extensions(extra: script)))
    }

    /// A `chapters` function returning /c/1 … /c/<count>, newest first.
    private func chapters(_ count: Int) -> String {
        """
        chapters: async function (url) {
          var list = [];
          for (var i = \(count); i >= 1; i--) list.push({ url: "/c/" + i, name: "Ch " + i, number: i });
          return list;
        }
        """
    }

    private let details = #"details: async function (url) { return { title: "From source", author: "A" }; }"#
    private let failingDetails = #"details: async function (url) { throw new Error("details down"); }"#

    func testSavesDetailsAndChaptersOfANewTitle() async throws {
        let repo = try LibraryRepository.inMemory()
        let result = try await refresher(repo, script: details + ",\n" + chapters(3)).refresh(ref)

        XCTAssertTrue(repo.manga(sourceId: ref.sourceId, url: ref.url) === result.manga)
        XCTAssertEqual(result.manga.title, "From source")
        XCTAssertEqual(result.manga.author, "A")
        XCTAssertEqual(result.manga.chapters.count, 3)
        XCTAssertTrue(result.newChapters.isEmpty, "a title's first fetch is not new chapters")
    }

    func testReportsOnlyChaptersThatWereNotThereBefore() async throws {
        let repo = try LibraryRepository.inMemory()
        _ = SourceFixture.manga(in: repo, chapters: 3)

        let result = try await refresher(repo, script: details + ",\n" + chapters(5)).refresh(ref)

        XCTAssertEqual(Set(result.newChapters.map(\.url)), ["/c/4", "/c/5"])
        XCTAssertEqual(result.manga.chapters.count, 5)
    }

    func testFailedDetailsStillSavesChapters() async throws {
        let repo = try LibraryRepository.inMemory()
        let result = try await refresher(repo, script: failingDetails + ",\n" + chapters(2)).refresh(ref)

        XCTAssertEqual(result.manga.title, "From listing")
        XCTAssertEqual(result.manga.chapters.count, 2)
    }

    func testFailedDetailsWithNoKnownTitleThrowsAndSavesNothing() async throws {
        let repo = try LibraryRepository.inMemory()
        let deepLink = MangaRef(sourceId: SourceFixture.sourceId, url: "/m", title: "", cover: "")
        do {
            _ = try await refresher(repo, script: failingDetails + ",\n" + chapters(2)).refresh(deepLink)
            XCTFail("expected the details error")
        } catch {}
        XCTAssertNil(repo.manga(sourceId: deepLink.sourceId, url: deepLink.url))
    }

    func testFailedDetailsOfASavedTitleKeepItsTitle() async throws {
        let repo = try LibraryRepository.inMemory()
        let manga = SourceFixture.manga(in: repo, chapters: 1)
        let deepLink = MangaRef(sourceId: SourceFixture.sourceId, url: "/m", title: "", cover: "")

        _ = try await refresher(repo, script: failingDetails + ",\n" + chapters(2)).refresh(deepLink)

        XCTAssertEqual(manga.title, "Manga")
        XCTAssertEqual(manga.chapters.count, 2)
    }

    func testFailedChaptersThrowsAndSavesNothing() async throws {
        let repo = try LibraryRepository.inMemory()
        let script = details + #", chapters: async function (url) { throw new Error("chapters down"); }"#
        do {
            _ = try await refresher(repo, script: script).refresh(ref)
            XCTFail("expected the chapters error")
        } catch {}
        XCTAssertNil(repo.manga(sourceId: ref.sourceId, url: ref.url))
    }

    func testWithoutMetadataDetailsAreNotFetched() async throws {
        let repo = try LibraryRepository.inMemory()
        let manga = SourceFixture.manga(in: repo, chapters: 1)

        _ = try await refresher(repo, script: details + ",\n" + chapters(1)).refresh(ref, metadata: false)

        XCTAssertEqual(manga.title, "Manga")
        XCTAssertEqual(manga.author, "")
    }

    func testKeepTitleSavesDetailsButNotTheTitle() async throws {
        let repo = try LibraryRepository.inMemory()
        let manga = SourceFixture.manga(in: repo, chapters: 1)

        _ = try await refresher(repo, script: details + ",\n" + chapters(1)).refresh(ref, keepTitle: true)

        XCTAssertEqual(manga.title, "Manga")
        XCTAssertEqual(manga.author, "A")
    }
}
