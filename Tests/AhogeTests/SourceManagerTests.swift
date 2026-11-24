import XCTest
@testable import Ahoge

@MainActor
final class SourceManagerTests: XCTestCase {
    private func makeManager(
        script: String = "var source = { popular: async function () { return { manga: [], hasNextPage: false }; } };",
        buildTimeout: TimeInterval = 30
    ) async throws -> SourceManager {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let index = """
        {"schema":1,"name":"R","sources":[{"id":"en.demo","name":"Demo","lang":"en","version":"1.0.0","runtime":1,"nsfw":false,
        "baseUrl":"https://demo.test","icon":null,"script":"dist/en.demo.js","sha256":"\(Data(script.utf8).sha256Hex)","health":{"status":"ok","checkedAt":null}}]}
        """
        let stub = StubTransport { request in
            request.url?.lastPathComponent == "index.json" ? (200, [:], Data(index.utf8), nil) : (200, [:], Data(script.utf8), nil)
        }
        let store = ExtensionStore(directory: directory, client: RepoClient(transport: stub))
        try await store.addRepo("https://r.test/index.json")
        try await store.install(try XCTUnwrap(store.rows().first?.source), from: "https://r.test/index.json")

        return SourceManager(extensions: store, buildTimeout: buildTimeout)
    }

    func testABuildThatNeverEndsTimesOut() async throws {
        let manager = try await makeManager(script: "var t = Date.now(); while (Date.now() - t < 3000) {} var source = {};", buildTimeout: 0.3)
        let start = Date()
        do {
            _ = try await manager.source("en.demo")
            XCTFail("expected timeout")
        } catch SourceError.timeout {}
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testJoinersGetSavedPreferences() async throws {
        defer { UserDefaults.standard.removeObject(forKey: SourcePreferenceStore.name(for: "en.demo")) }
        SourcePreferenceStore.set(.string("x"), for: "mode", sourceId: "en.demo")
        let script = """
        var source = { preferences: async function () { return []; }, popular: async function () { return { manga: [{ url: (this.prefs && this.prefs.mode) || "none", title: "t", cover: "" }], hasNextPage: false }; } };
        """
        let manager = try await makeManager(script: script)
        async let a = manager.source("en.demo")
        async let b = manager.source("en.demo")
        let (x, y) = try await (a, b)
        for source in [x, y] {
            let page = try await source.popular(page: 1)
            XCTAssertEqual(page.manga.first?.url, "x")
        }
    }

    func testCachesUntilScriptChangesAndReportsMissing() async throws {
        let manager = try await makeManager()
        let first = try await manager.source("en.demo")
        let again = try await manager.source("en.demo")
        XCTAssertTrue(again === first)
        let page = try await first.popular(page: 1)
        XCTAssertTrue(page.manga.isEmpty)
        do {
            _ = try await manager.source("en.missing")
            XCTFail("expected notInstalled")
        } catch {
            XCTAssertEqual(error as? SourceError, .notInstalled("en.missing"))
        }
    }

    func testConcurrentRequestsShareOneBuild() async throws {
        let manager = try await makeManager()
        async let a = manager.source("en.demo")
        async let b = manager.source("en.demo")
        let (x, y) = try await (a, b)
        XCTAssertTrue(x === y)
    }

    func testATimedOutSourceIsReplacedOnItsNextUse() async throws {
        let manager = try await makeManager()
        let first = try await manager.source("en.demo")
        manager.sourceTimedOut("en.demo", try XCTUnwrap(first as? ScriptSource))
        let second = try await manager.source("en.demo")
        XCTAssertFalse(second === first)
        manager.sourceTimedOut("en.demo", try XCTUnwrap(first as? ScriptSource))
        let third = try await manager.source("en.demo")
        XCTAssertTrue(third === second)
    }
}
