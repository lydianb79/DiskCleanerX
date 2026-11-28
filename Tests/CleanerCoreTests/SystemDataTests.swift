import XCTest
@testable import CleanerCore

final class SystemDataTests: XCTestCase {
    var home: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appendingPathComponent("MacCleanerSystemDataTests-\(UUID().uuidString)")
        for dir in [
            "Library/Caches/com.example.app",
            "Library/Application Support/ChatApp/Cache", "Library/Application Support/ChatApp/Code Cache",
            "Library/Application Support/ChatApp/Local Storage", "Library/Application Support/ChatApp/GPUCache",
            "Library/Application Support/ChatApp/Cookies",
            "Library/Application Support/PlainTool/Cache",
            "Library/Parallels/Downloads", "Library/iTunes/iPhone Software Updates",
            "Documents/Projects", ".ssh",
        ] {
            try fm.createDirectory(at: url(dir), withIntermediateDirectories: true)
        }
        try write("Library/Application Support/ChatApp/Cache/data_1", size: 2_000_000)
        try write("Library/Application Support/ChatApp/Code Cache/js", size: 1_500_000)
        try write("Library/Application Support/ChatApp/Local Storage/leveldb", size: 2_000_000)
        try write("Library/Application Support/PlainTool/Cache/important.db", size: 2_000_000)
        try write("Library/Parallels/Downloads/windows.iso", size: 3_000_000)
        try write("Library/iTunes/iPhone Software Updates/iPhone.ipsw", size: 3_000_000)
        try write("Library/Caches/com.example.app/blob", size: 100_000)
        try write("Documents/Projects/video.mov", size: 500_000)
        try write(".ssh/id_ed25519", size: 100)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: home) }

    private func url(_ rel: String) -> URL { home.appendingPathComponent(rel) }
    private func write(_ rel: String, size: Int) throws { try Data(repeating: 3, count: size).write(to: url(rel)) }

    private func scanner(running: RunningSoftware = RunningSoftware()) -> DiskScanner {
        DiskScanner(home: home, running: running, mountedImages: [], isInstalled: { _ in true },
                    isInstalledName: { _ in true })
    }

    // MARK: Web caches

    func testWebCachesOnlyFromWebAppDataFolders() {
        let names = scanner().scan(Catalog.category(.webCaches)).items.map(\.name)
        XCTAssertTrue(names.contains("ChatApp  ·  Cache"))
        XCTAssertTrue(names.contains("ChatApp  ·  Code Cache"))
        XCTAssertFalse(names.contains { $0.hasPrefix("PlainTool") }, "no evidence it is a web app – could be real data")
        XCTAssertFalse(names.contains { $0.contains("Local Storage") }, "logins and settings are never touched")
    }

    func testGuardOnlyAllowsCacheFoldersForWebCaches() {
        let guardian = SafetyGuard(home: home)
        XCTAssertTrue(guardian.validate(url("Library/Application Support/ChatApp/Cache"), for: .webCaches).isAllowed)
        XCTAssertFalse(guardian.validate(url("Library/Application Support/ChatApp/Local Storage"), for: .webCaches).isAllowed)
        XCTAssertFalse(guardian.validate(url("Library/Application Support/ChatApp"), for: .webCaches).isAllowed)
        XCTAssertFalse(guardian.validate(url("Library/Application Support/ChatApp/Cache/data_1"), for: .webCaches).isAllowed)
    }

    func testWebCachesOfRunningAppAreInUseWithQuitButton() {
        var running = RunningSoftware(bundleIDs: ["com.example.chatapp"], appNames: ["ChatApp"])
        running.bundleIDsByName = ["chatapp": "com.example.chatapp"]
        let result = scanner(running: running).scan(Catalog.category(.webCaches))
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertTrue(result.skipped.allSatisfy { $0.inUse && $0.blockingApps == ["com.example.chatapp"] })
        XCTAssertFalse(result.skipped.isEmpty)
    }

    func testCleanerRechecksTheOwningAppOfAWebCache() {
        let items = scanner().scan(Catalog.category(.webCaches)).items
        var running = RunningSoftware(bundleIDs: ["com.example.chatapp"], appNames: ["ChatApp"])
        running.bundleIDsByName = ["chatapp": "com.example.chatapp"]
        let outcome = Cleaner(home: home).clean(items, mode: .deletePermanently, running: running)
        XCTAssertTrue(outcome.removedIDs.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: url("Library/Application Support/ChatApp/Cache/data_1").path))
    }

    // MARK: Installer images, Simulator runtimes

    func testInstallerImagesAreFoundButNotPreselected() {
        let items = scanner().scan(Catalog.category(.installerImages)).items
        XCTAssertEqual(Set(items.map(\.name)), ["windows.iso", "iPhone.ipsw"])
        XCTAssertTrue(items.allSatisfy { !$0.preselect })
    }

    func testSimulatorRuntimeParsing() {
        let json = """
        {"A1": {"identifier": "A1", "version": "17.2", "build": "21C62", "platformIdentifier": "com.apple.platform.iphonesimulator",
                "sizeBytes": 7300000000, "deletable": true, "state": "Ready"},
         "B2": {"identifier": "B2", "version": "10.2", "build": "21S364", "platformIdentifier": "com.apple.platform.watchsimulator",
                "sizeBytes": 3100000000, "deletable": false}}
        """
        let runtimes = ToolCleanups.parseRuntimes(Data(json.utf8))
        XCTAssertEqual(runtimes.map(\.platform), ["iOS", "watchOS"])
        XCTAssertEqual(runtimes.first?.size, 7_300_000_000)
        XCTAssertEqual(runtimes.first?.deletable, true)
        XCTAssertEqual(runtimes.last?.deletable, false)
    }

    // MARK: Space Lens

    func testTreemapFillsTheRectProportionally() {
        let values: [Double] = [50, 25, 15, 10]
        let rect = CGRect(x: 0, y: 0, width: 400, height: 200)
        let tiles = SpaceLens.treemap(values, in: rect)
        let total = tiles.reduce(0.0) { $0 + Double($1.width * $1.height) }
        XCTAssertEqual(total, 80_000, accuracy: 1)
        for (value, tile) in zip(values, tiles) {
            XCTAssertEqual(Double(tile.width * tile.height), value / 100 * 80_000, accuracy: 1)
            XCTAssertTrue(rect.insetBy(dx: -0.01, dy: -0.01).contains(tile))
        }
        XCTAssertEqual(SpaceLens.treemap([], in: rect), [])
    }

    func testSpaceLensMayOnlyTrashYourOwnFiles() {
        let guardian = SafetyGuard(home: home)
        XCTAssertTrue(guardian.validate(url("Documents/Projects/video.mov"), for: .spaceLens).isAllowed)
        XCTAssertTrue(guardian.validate(url("Documents/Projects"), for: .spaceLens).isAllowed)
        XCTAssertFalse(guardian.validate(url("Documents"), for: .spaceLens).isAllowed, "never a whole personal folder")
        XCTAssertFalse(guardian.validate(url("Library/Caches/com.example.app"), for: .spaceLens).isAllowed)
        XCTAssertFalse(guardian.validate(url(".ssh"), for: .spaceLens).isAllowed)
        XCTAssertEqual(SpaceLens.personalRoot(of: url("Documents/Projects/video.mov"), home: home), "Documents")
        XCTAssertNil(SpaceLens.personalRoot(of: url("Library/Caches"), home: home))
    }

    // MARK: System Data

    func testSystemDataReportMeasuresKnownLocations() {
        let entries = SystemDataReport.measure(home: home, disk: DiskInfo(total: 100, available: 60, free: 40))
        let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        XCTAssertEqual(byID["purgeable"]?.size, 20)
        XCTAssertGreaterThan(byID["caches"]?.size ?? 0, 0)
        XCTAssertEqual(byID["caches"]?.link, .category(.userCaches))
        XCTAssertGreaterThan(byID["hidden"]?.size ?? 0, 0)
        XCTAssertGreaterThan(byID["parallels"]?.size ?? 0, 0)
        XCTAssertEqual(byID["mail"]?.size, nil, "needs Full Disk Access – not measured")
        XCTAssertEqual(byID["mail"]?.link, .fullDiskAccess)
        // Sorted biggest first, unmeasurable last.
        let sizes = entries.map { $0.size ?? -1 }
        XCTAssertEqual(sizes, sizes.sorted(by: >))
    }
}
