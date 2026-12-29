import XCTest
@testable import CleanerCore

final class SafetyTests: XCTestCase {
    var home: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appendingPathComponent("DiskCleanerXTests-\(UUID().uuidString)")
        for dir in ["Library/Caches/com.example.app/sub", "Library/Caches/com.apple.bird",
                    "Library/Caches/com.apple.Safari", "Library/Caches/com.apple.somedaemon",
                    "Library/Caches/CloudKit", "Library/Logs/DiskCleanerX", "Documents", "Downloads", ".Trash"] {
            try fm.createDirectory(at: home.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try write("Library/Caches/com.example.app/sub/blob.bin", size: 50_000)
        try write("Library/Caches/com.apple.Safari/cache.db", size: 1000)
        try write("Documents/important.txt", size: 10)
        try write("Downloads/Installer.dmg", size: 5000)
        try write("Downloads/Report.pdf", size: 5000)
        try write(".Trash/old.txt", size: 2000)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: home)
    }

    private func write(_ rel: String, size: Int) throws {
        try Data(repeating: 7, count: size).write(to: home.appendingPathComponent(rel))
    }

    private func url(_ rel: String) -> URL { home.appendingPathComponent(rel) }

    // MARK: SafetyGuard

    func testAllowsChildOfApprovedRoot() {
        let guardian = SafetyGuard(home: home)
        XCTAssertEqual(guardian.validate(url("Library/Caches/com.example.app")), .allowed)
        XCTAssertEqual(guardian.validate(url("Library/Caches/com.apple.Safari")), .allowed)
        XCTAssertEqual(guardian.validate(url(".Trash/old.txt")), .allowed)
    }

    func testDeniesRootsThemselvesAndUnapprovedLocations() {
        let guardian = SafetyGuard(home: home)
        XCTAssertFalse(guardian.validate(url("Library/Caches")).isAllowed)
        XCTAssertFalse(guardian.validate(url("Library")).isAllowed)
        XCTAssertFalse(guardian.validate(home).isAllowed)
        XCTAssertFalse(guardian.validate(url("Documents/important.txt")).isAllowed)
        XCTAssertFalse(guardian.validate(url("Documents")).isAllowed)
    }

    func testDeniesSystemLocations() {
        let guardian = SafetyGuard(home: home)
        for path in ["/System/Library", "/Library/Caches", "/usr/bin", "/Applications/Safari.app", "/private/etc/hosts"] {
            XCTAssertFalse(guardian.validate(URL(fileURLWithPath: path)).isAllowed, path)
        }
    }

    func testDeniesProtectedAndAppleSystemCaches() {
        let guardian = SafetyGuard(home: home)
        XCTAssertFalse(guardian.validate(url("Library/Caches/com.apple.bird")).isAllowed)
        XCTAssertFalse(guardian.validate(url("Library/Caches/CloudKit")).isAllowed)
        XCTAssertFalse(guardian.validate(url("Library/Caches/com.apple.somedaemon")).isAllowed)
        XCTAssertFalse(guardian.validate(url("Library/Logs/DiskCleanerX")).isAllowed)
    }

    func testDotDotTraversalIsDenied() {
        let guardian = SafetyGuard(home: home)
        let sneaky = URL(fileURLWithPath: home.path + "/Library/Caches/../../Documents/important.txt")
        XCTAssertFalse(guardian.validate(sneaky).isAllowed)
    }

    func testSymlinkCannotRedirectIntoProtectedFolder() throws {
        try fm.createSymbolicLink(at: url("Library/Caches/evil"), withDestinationURL: url("Documents"))
        let guardian = SafetyGuard(home: home)
        // Anything *through* the link resolves to ~/Documents and is denied.
        XCTAssertFalse(guardian.validate(url("Library/Caches/evil/important.txt")).isAllowed)
        // The link itself may be removed – and removing it must leave the target intact.
        XCTAssertEqual(guardian.validate(url("Library/Caches/evil")), .allowed)
    }

    func testRootThatIsASymlinkOutOfHomeIsIgnored() throws {
        let outside = fm.temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString)")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: outside) }
        try fm.createDirectory(at: url(".npm"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: url(".npm/_cacache"), withDestinationURL: outside)
        let guardian = SafetyGuard(home: home)
        XCTAssertFalse(guardian.rootPaths.contains { $0.hasSuffix("_cacache") || $0.contains("outside-") })
    }

    // MARK: Running software

    func testOwningAppMatching() {
        let running = RunningSoftware(bundleIDs: ["com.google.Chrome", "org.mozilla.firefox"],
                                      appNames: ["Google Chrome", "Firefox"])
        XCTAssertNotNil(running.owningApp(forEntry: "com.google.Chrome"))
        XCTAssertNotNil(running.owningApp(forEntry: "com.google.Chrome.helper"))
        XCTAssertNotNil(running.owningApp(forEntry: "Google"))
        XCTAssertNotNil(running.owningApp(forEntry: "Firefox"))
        XCTAssertNotNil(running.owningApp(forEntry: "Mozilla"))
        XCTAssertNil(running.owningApp(forEntry: "com.spotify.client"))
    }

    // MARK: DiskScanner + Cleaner

    func testScannerFindsCachesAndSkipsRunningApps() {
        let running = RunningSoftware(bundleIDs: ["com.example.app"])
        let scanner = DiskScanner(home: home, running: running, mountedImages: [],
                              now: Date().addingTimeInterval(7 * 86_400))
        let result = scanner.scan(Catalog.category(.userCaches))
        XCTAssertFalse(result.items.contains { $0.name == "com.example.app" })
        XCTAssertTrue(result.skipped.contains { $0.name == "com.example.app" })
        XCTAssertTrue(result.items.contains { $0.name == "com.apple.Safari" })
        XCTAssertFalse(result.items.contains { $0.name.hasPrefix("com.apple.bird") || $0.name == "CloudKit" })
    }

    func testRecentlyUsedCachesAreNotPreselected() {
        let scanner = DiskScanner(home: home, running: RunningSoftware(), mountedImages: [])
        let item = scanner.scan(Catalog.category(.userCaches)).items.first { $0.name == "com.example.app" }
        XCTAssertNotNil(item)
        XCTAssertEqual(item?.preselect, false)
    }

    func testDownloadsAreNeverPreselected() {
        let scanner = DiskScanner(home: home, running: RunningSoftware(), mountedImages: [],
                              now: Date().addingTimeInterval(400 * 86_400))
        let installers = scanner.scan(Catalog.category(.installers)).items
        let old = scanner.scan(Catalog.category(.oldDownloads)).items
        XCTAssertEqual(installers.map(\.name), ["Installer.dmg"])
        XCTAssertEqual(old.map(\.name), ["Report.pdf"])
        XCTAssertTrue((installers + old).allSatisfy { !$0.preselect })
    }

    func testMountedDiskImageIsSkipped() {
        let mounted: Set<String> = [url("Downloads/Installer.dmg").resolvingSymlinksInPath().path.lowercased()]
        let scanner = DiskScanner(home: home, running: RunningSoftware(), mountedImages: mounted)
        let result = scanner.scan(Catalog.category(.installers))
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.skipped.first?.reason, "Disk image is currently mounted")
    }

    func testCleanerRemovesOnlyValidatedItems() throws {
        try fm.createSymbolicLink(at: url("Library/Caches/evil"), withDestinationURL: url("Documents"))
        let scanner = DiskScanner(home: home, running: RunningSoftware(), mountedImages: [],
                              now: Date().addingTimeInterval(7 * 86_400))
        let items = scanner.scan(Catalog.category(.userCaches)).items
        // A forged item pointing at Documents must be refused.
        let forged = CleanItem(url: url("Documents/important.txt"), category: .userCaches,
                               rootPath: "Library/Caches", size: 10, lastModified: nil, note: nil, preselect: true)
        let outcome = Cleaner(home: home).clean(items + [forged], mode: .deletePermanently, running: RunningSoftware())

        XCTAssertFalse(fm.fileExists(atPath: url("Library/Caches/com.example.app").path))
        XCTAssertTrue(fm.fileExists(atPath: url("Documents/important.txt").path))
        XCTAssertTrue(fm.fileExists(atPath: url("Library/Caches/com.apple.bird").path))
        XCTAssertTrue(outcome.failures.contains { $0.path.hasSuffix("Documents/important.txt") })
        XCTAssertGreaterThan(outcome.deletedBytes, 0)
        XCTAssertTrue(fm.fileExists(atPath: url("Library/Logs/DiskCleanerX/cleanup.log").path))
    }

    func testCleanerRechecksRunningAppsBeforeRemoving() {
        let scanner = DiskScanner(home: home, running: RunningSoftware(), mountedImages: [],
                              now: Date().addingTimeInterval(7 * 86_400))
        let items = scanner.scan(Catalog.category(.userCaches)).items.filter { $0.name == "com.example.app" }
        // The app was launched after the scan.
        let outcome = Cleaner(home: home).clean(items, mode: .deletePermanently,
                                                running: RunningSoftware(bundleIDs: ["com.example.app"]))
        XCTAssertTrue(fm.fileExists(atPath: url("Library/Caches/com.example.app").path))
        XCTAssertEqual(outcome.failures.count, 1)
    }

    func testHistoryFromBeforeTheRenameIsCarriedOverOnce() throws {
        let old = home.appendingPathComponent("Library/Logs/MacCleaner")
        try? fm.removeItem(at: home.appendingPathComponent("Library/Logs/DiskCleanerX"))
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: old.appendingPathComponent("history.jsonl"))
        XCTAssertTrue(LegacyData.migrateLogs(home: home))
        XCTAssertTrue(fm.fileExists(atPath: home.appendingPathComponent("Library/Logs/DiskCleanerX/history.jsonl").path))
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        // Never overwrites: a second old folder is left alone once the new one exists.
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        XCTAssertFalse(LegacyData.migrateLogs(home: home))
        XCTAssertTrue(fm.fileExists(atPath: old.path))
        XCTAssertFalse(SafetyGuard(home: home).validate(old).isAllowed, "the old History folder is protected too")
    }
}
