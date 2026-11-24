import XCTest
@testable import Ahoge

@MainActor
final class AppServicesTests: XCTestCase {
    private func makeServices(database: URL) -> AppServices {
        let store = ExtensionStore(
            directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            client: RepoClient(transport: StubTransport.text("", status: 500))
        )
        return AppServices(
            extensions: store,
            sources: SourceManager(extensions: store),
            open: { try LibraryRepository.open(at: database) },
            onLoaded: { _ in }
        )
    }

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func testLoadsFromADatabaseFile() async throws {
        let services = makeServices(database: try makeFolder().appendingPathComponent("library.sqlite"))
        guard case .loading = services.state else { return XCTFail("expected loading, got \(services.state)") }
        let loaded = await services.ready()
        XCTAssertNotNil(loaded)
        guard case .loaded = services.state else { return XCTFail("expected loaded, got \(services.state)") }
    }

    func testReportsTheErrorThenRetrySucceedsOnceThePathIsFixed() async throws {
        // A directory where the database file should be cannot open as SQLite.
        let database = try makeFolder()
        let services = makeServices(database: database)
        _ = await services.ready()
        guard case .failed(let error) = services.state else { return XCTFail("expected failed, got \(services.state)") }
        XCTAssertFalse(error.localizedDescription.isEmpty)
        try FileManager.default.removeItem(at: database)
        services.load()
        _ = await services.ready()
        guard case .loaded = services.state else { return XCTFail("expected loaded, got \(services.state)") }
    }

    func testRestoresNavigationBeforeShowingTheLibrary() async throws {
        final class Probe {
            var services: AppServices?
            var calls = 0
            var wasLoading = false
        }
        let probe = Probe()
        let store = ExtensionStore(
            directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            client: RepoClient(transport: StubTransport.text("", status: 500))
        )
        let database = try makeFolder().appendingPathComponent("library.sqlite")
        let services = AppServices(
            extensions: store,
            sources: SourceManager(extensions: store),
            open: { try LibraryRepository.open(at: database) },
            onLoaded: { _ in
                probe.calls += 1
                if case .loading = probe.services?.state { probe.wasLoading = true }
            }
        )
        probe.services = services
        _ = await services.ready()
        XCTAssertEqual(probe.calls, 1)
        XCTAssertTrue(probe.wasLoading)
    }

    func testBackgroundContextWaitsForTheLoad() async throws {
        BackgroundRefresh.context = nil
        BackgroundRefresh.services = nil
        let services = makeServices(database: try makeFolder().appendingPathComponent("library.sqlite"))
        let context = await BackgroundRefresh.currentContext()
        XCTAssertNotNil(context)
        guard case .loaded = services.state else { return XCTFail("expected loaded, got \(services.state)") }
    }

    func testBackgroundContextIsNilWhenTheLoadFails() async throws {
        BackgroundRefresh.context = nil
        BackgroundRefresh.services = nil
        let services = makeServices(database: try makeFolder())
        let context = await BackgroundRefresh.currentContext()
        XCTAssertNil(context)
        guard case .failed = services.state else { return XCTFail("expected failed, got \(services.state)") }
    }
}
