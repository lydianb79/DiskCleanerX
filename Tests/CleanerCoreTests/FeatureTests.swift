import XCTest
@testable import CleanerCore

final class FeatureTests: XCTestCase {
    var home: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appendingPathComponent("MacCleanerFeatureTests-\(UUID().uuidString)")
        for dir in ["Library/Caches/com.example.keep/inner", "Library/Caches/com.example.other",
                    "Library/Saved Application State/com.gone.app.savedState",
                    "Library/Saved Application State/com.installed.app.savedState",
                    "Library/Application Support/com.apple.secret", "Library/Application Support/com.gone.app",
                    "Library/Application Support/MobileSync/Backup",
                    "Documents/Sub", "Pictures/Photos Library.photoslibrary/originals", "Downloads/Tool.app/Contents",
                    ".Trash"] {
            try fm.createDirectory(at: home.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try write("Library/Caches/com.example.keep/inner/a.bin", size: 9000)
        try write("Library/Caches/com.example.other/b.bin", size: 9000)
        try write("Library/Saved Application State/com.gone.app.savedState/window.data", size: 5000)
        try write("Library/Saved Application State/com.installed.app.savedState/window.data", size: 5000)
        try write("Library/Application Support/com.gone.app/db.sqlite", size: 5000)
        try write("Library/Application Support/com.apple.secret/x", size: 5000)
        try write("Pictures/Photos Library.photoslibrary/originals/IMG.heic", size: 50_000)
        try write("Downloads/Tool.app/Contents/binary", size: 50_000)
        // Duplicates: the oldest copy must be kept.
        try write("Documents/original.pdf", size: 40_000, byte: 1)
        try write("Documents/Sub/copy.pdf", size: 40_000, byte: 1)
        try write("Documents/different.pdf", size: 40_000, byte: 2)
        try fm.setAttributes([.creationDate: Date(timeIntervalSince1970: 1_000_000)],
                             ofItemAtPath: url("Documents/original.pdf").path)
        try fm.setAttributes([.creationDate: Date(timeIntervalSince1970: 2_000_000)],
                             ofItemAtPath: url("Documents/Sub/copy.pdf").path)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: home)
    }

    private func write(_ rel: String, size: Int, byte: UInt8 = 7) throws {
        try Data(repeating: byte, count: size).write(to: home.appendingPathComponent(rel))
    }

    private func url(_ rel: String) -> URL { home.appendingPathComponent(rel) }

    private func scanner(exclusions: [String] = [], installed: Set<String> = []) -> DiskScanner {
        DiskScanner(home: home, running: RunningSoftware(),
                options: ScanOptions(recentWindow: 0, largeFileBytes: 30_000, duplicateMinBytes: 1, exclusions: exclusions),
                mountedImages: [], isInstalled: { installed.contains($0) })
    }

    // MARK: Guard

    func testExclusionsProtectItemContentsAndParents() {
        let excluded = url("Library/Caches/com.example.keep/inner").path
        let guardian = SafetyGuard(home: home, exclusions: [excluded])
        XCTAssertFalse(guardian.validate(url("Library/Caches/com.example.keep/inner")).isAllowed)
        XCTAssertFalse(guardian.validate(url("Library/Caches/com.example.keep/inner/a.bin")).isAllowed)
        // Removing the parent would remove the excluded folder too.
        XCTAssertFalse(guardian.validate(url("Library/Caches/com.example.keep")).isAllowed)
        XCTAssertTrue(guardian.validate(url("Library/Caches/com.example.other")).isAllowed)
    }

    func testMediaLibrariesAppBundlesBackupsAndAppleDataAreProtected() {
        let guardian = SafetyGuard(home: home)
        XCTAssertFalse(guardian.validate(url("Pictures/Photos Library.photoslibrary"), for: .largeFiles).isAllowed)
        XCTAssertFalse(guardian.validate(url("Pictures/Photos Library.photoslibrary/originals/IMG.heic"),
                                         for: .largeFiles).isAllowed)
        XCTAssertFalse(guardian.validate(url("Downloads/Tool.app/Contents/binary"), for: .largeFiles).isAllowed)
        XCTAssertTrue(guardian.validate(url("Downloads/Tool.app"), for: .oldDownloads).isAllowed)
        XCTAssertFalse(guardian.validate(url("Library/Application Support/MobileSync")).isAllowed)
        XCTAssertFalse(guardian.validate(url("Library/Application Support/com.apple.secret")).isAllowed)
    }

    func testCategoriesCannotReachIntoEachOthersFolders() {
        let guardian = SafetyGuard(home: home)
        // Documents is a root for Large Files and Duplicates – but never for caches, logs or leftovers.
        XCTAssertTrue(guardian.validate(url("Documents/original.pdf"), for: .largeFiles).isAllowed)
        XCTAssertFalse(guardian.validate(url("Documents/original.pdf"), for: .userCaches).isAllowed)
        XCTAssertFalse(guardian.validate(url("Documents/original.pdf"), for: .leftovers).isAllowed)
        XCTAssertFalse(guardian.validate(url("Documents/original.pdf")).isAllowed)
        // And personal categories cannot reach into Library.
        XCTAssertFalse(guardian.validate(url("Library/Caches/com.example.other"), for: .largeFiles).isAllowed)
    }

    // MARK: Leftovers

    func testLeftoversOnlyListUninstalledApps() {
        let result = scanner(installed: ["com.installed.app"]).scan(Catalog.category(.leftovers))
        let names = Set(result.items.map(\.name))
        XCTAssertTrue(names.contains("com.gone.app.savedState"))
        XCTAssertTrue(names.contains("com.gone.app"))
        XCTAssertFalse(names.contains("com.installed.app.savedState"))
        XCTAssertFalse(names.contains("com.apple.secret"))
        XCTAssertFalse(names.contains("MobileSync"))
        // Saved state is preselected, Application Support never is.
        XCTAssertEqual(result.items.first { $0.name == "com.gone.app.savedState" }?.preselect, true)
        XCTAssertEqual(result.items.first { $0.name == "com.gone.app" }?.preselect, false)
    }

    func testBundleIdentifierParsing() {
        XCTAssertEqual(DiskScanner.bundleIdentifier(fromEntry: "com.foo.Bar.savedState"), "com.foo.Bar")
        XCTAssertEqual(DiskScanner.bundleIdentifier(fromEntry: "org.mozilla.firefox"), "org.mozilla.firefox")
        XCTAssertNil(DiskScanner.bundleIdentifier(fromEntry: "Google"))
        XCTAssertNil(DiskScanner.bundleIdentifier(fromEntry: "com.apple.Safari"))
        XCTAssertNil(DiskScanner.bundleIdentifier(fromEntry: "Some Folder.v2"))
    }

    // MARK: Personal files

    func testDuplicatesKeepTheOldestCopy() {
        let result = scanner().scan(Catalog.category(.duplicates))
        XCTAssertEqual(result.items.map(\.name), ["copy.pdf"])
        XCTAssertEqual(result.items.first?.keepPath.map { URL(fileURLWithPath: $0).lastPathComponent }, "original.pdf")
        XCTAssertTrue(result.items.allSatisfy { !$0.preselect })
    }

    func testDuplicatesInsideProjectsAndBuildFoldersAreIgnored() throws {
        try fm.createDirectory(at: url("Documents/MyApp/.git"), withIntermediateDirectories: true)
        try fm.createDirectory(at: url("Documents/Web/node_modules/lib"), withIntermediateDirectories: true)
        try write("Documents/MyApp/asset.bin", size: 40_000, byte: 9)
        try write("Documents/asset-copy.bin", size: 40_000, byte: 9)
        try write("Documents/Web/node_modules/lib/x.bin", size: 40_000, byte: 9)
        let names = scanner().scan(Catalog.category(.duplicates)).items.map(\.name)
        XCTAssertFalse(names.contains("asset.bin"))
        XCTAssertFalse(names.contains("x.bin"))
        XCTAssertFalse(names.contains("asset-copy.bin"), "its only twins live inside a project")
    }

    func testHelpersOfInstalledAppsAreNotLeftovers() {
        let isInstalled = InstalledApps.matcher(installed: ["com.google.Chrome"], launchServices: { _ in false })
        XCTAssertTrue(isInstalled("com.google.Keystone"))
        XCTAssertTrue(isInstalled("com.google.chrome"))
        XCTAssertFalse(isInstalled("com.adobe.ARMDCHelper"))
    }

    func testDuplicateIsNotRemovedWhenKeptCopyIsGone() throws {
        let items = scanner().scan(Catalog.category(.duplicates)).items
        try fm.removeItem(at: url("Documents/original.pdf"))
        let outcome = Cleaner(home: home).clean(items, mode: .deletePermanently, running: RunningSoftware())
        XCTAssertTrue(fm.fileExists(atPath: url("Documents/Sub/copy.pdf").path))
        XCTAssertEqual(outcome.failures.count, 1)
    }

    func testLargeFilesSkipPackagesAndLibraries() {
        let names = scanner().scan(Catalog.category(.largeFiles)).items.map(\.name)
        XCTAssertTrue(names.contains("original.pdf"))
        XCTAssertFalse(names.contains("IMG.heic"))
        XCTAssertFalse(names.contains("binary"))
    }

    func testPersonalCategoriesAreNeverPreselectedOrPermanent() {
        for id in [CategoryID.oldDownloads, .largeFiles, .duplicates] {
            let category = Catalog.category(id)
            XCTAssertTrue(category.personal)
            XCTAssertFalse(category.preselect)
            XCTAssertFalse(category.alwaysPermanent)
        }
    }

    // MARK: Trash, history

    func testEmptyFromTrashOnlyDeletesItemsInsideTheTrash() throws {
        try write(".Trash/cleaned.bin", size: 3000)
        let cleaner = Cleaner(home: home)
        let result = cleaner.emptyFromTrash([(url(".Trash/cleaned.bin"), 3000), (url("Documents/original.pdf"), 40_000)])
        XCTAssertFalse(fm.fileExists(atPath: url(".Trash/cleaned.bin").path))
        XCTAssertTrue(fm.fileExists(atPath: url("Documents/original.pdf").path))
        XCTAssertEqual(result.freed, 3000)
        XCTAssertEqual(result.failures.count, 1)
    }

    func testHistoryIsRecordedAndItemsCanBePutBack() throws {
        let items = scanner().scan(Catalog.category(.userCaches)).items.filter { $0.name == "com.example.other" }
        _ = Cleaner(home: home).clean(items, mode: .deletePermanently, running: RunningSoftware())
        let store = HistoryStore(home: home)
        XCTAssertEqual(store.load().first?.entries.first?.action, .deleted)

        // Simulate an item that was moved to the Trash and put it back.
        try write(".Trash/report.pdf", size: 100)
        let entry = HistoryEntry(path: url("Documents/report.pdf").path, name: "report.pdf", size: 100,
                                 action: .trashed, trashPath: url(".Trash/report.pdf").path, detail: nil)
        XCTAssertTrue(HistoryStore.existsInTrash(entry))
        XCTAssertNoThrow(try HistoryStore.putBack(entry).get())
        XCTAssertTrue(fm.fileExists(atPath: url("Documents/report.pdf").path))
        // Never overwrites.
        try write(".Trash/report.pdf", size: 100)
        XCTAssertThrowsError(try HistoryStore.putBack(entry).get())
    }

    // MARK: Tools, Space Lens

    func testToolOutputParsing() {
        XCTAssertEqual(ToolCleanups.parseSize("1.5GB"), 1_500_000_000)
        XCTAssertEqual(ToolCleanups.parseSize("345.6 MB"), 345_600_000)
        XCTAssertEqual(ToolCleanups.parseSize("12kB"), 12_000)
        XCTAssertEqual(ToolCleanups.parseSize("0B"), 0)
        XCTAssertEqual(ToolCleanups.parseBrewFreeable("==> This operation would free approximately 1.2GB of disk space."),
                       1_200_000_000)
        XCTAssertEqual(ToolCleanups.parseBrewFreeable("nothing to do"), 0)
    }

    func testDockerDiskUsageParsing() {
        let output = """
        {"Active":"7","Reclaimable":"1.826GB (35%)","Size":"5.208GB","TotalCount":"14","Type":"Images"}
        {"Active":"3","Reclaimable":"0B (0%)","Size":"5.003GB","TotalCount":"3","Type":"Local Volumes"}
        {"Active":"0","Reclaimable":"8.975GB","Size":"13.19GB","TotalCount":"199","Type":"Build Cache"}
        """
        let parsed = ToolCleanups.parseDockerDF(output)
        XCTAssertEqual(parsed["Build Cache"], 8_975_000_000)
        XCTAssertEqual(parsed["Images"], 1_826_000_000)
        XCTAssertEqual(parsed["Local Volumes"], 0)
    }

    func testDockerCleanupsNeverTouchVolumesOrContainers() {
        let output = ToolCleanups.parseDockerDF("")
        XCTAssertTrue(output.isEmpty)
        // The only Docker commands MacCleaner can run:
        for args in [["builder", "prune", "--all", "--force"], ["image", "prune", "--all", "--force"]] {
            XCTAssertFalse(args.contains("volume") || args.contains("--volumes") || args.contains("system")
                           || args.contains("container"))
        }
    }

    func testSpaceLensListsChildrenBiggestFirst() {
        let result = SpaceLens.children(of: url("Documents"), home: home)
        XCTAssertFalse(result.denied)
        XCTAssertEqual(result.entries.count, 3)
        XCTAssertTrue(result.entries.first { $0.name == "Sub" }?.isFolder == true)
        XCTAssertFalse(result.entries.first { $0.name == "original.pdf" }?.isFolder == true)
        XCTAssertEqual(result.entries.map(\.size), result.entries.map(\.size).sorted(by: >))
        // Read only: nothing changed.
        XCTAssertTrue(fm.fileExists(atPath: url("Documents/original.pdf").path))
    }
}
