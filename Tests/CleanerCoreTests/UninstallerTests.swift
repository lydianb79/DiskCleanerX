import XCTest
@testable import CleanerCore

final class UninstallerTests: XCTestCase {
    var home: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appendingPathComponent("DiskCleanerXUninstallTests-\(UUID().uuidString)")
        for dir in Uninstaller.libraryFolders + [
            ".lmstudio/models", ".ssh", "Applications/Fake Tool.app/Contents", "Applications/Apple Thing.app/Contents",
            "Documents/Elsewhere.app/Contents",
            "Library/Caches/com.test.fake", "Library/Caches/com.test.fake.ShipIt", "Library/Caches/com.test.fakeother",
            "Library/Application Support/Fake Tool",
            "Library/Application Support/LM Studio/Local Storage", "Library/Application Support/LM Studio/GPUCache",
            "Library/Application Support/LM Studio/Code Cache",
            "Library/Application Support/Docker Desktop/Local Storage", "Library/Application Support/Docker Desktop/GPUCache",
            "Library/Application Support/Docker Desktop/Cookies",
            "Library/Application Support/SomeTool",
        ] {
            try fm.createDirectory(at: url(dir), withIntermediateDirectories: true)
        }
        try plist(["CFBundleIdentifier": "com.test.fake", "CFBundleName": "Fake Tool", "CFBundleShortVersionString": "1.0"],
                  to: "Applications/Fake Tool.app/Contents/Info.plist")
        try plist(["CFBundleIdentifier": "com.apple.thing", "CFBundleName": "Apple Thing"],
                  to: "Applications/Apple Thing.app/Contents/Info.plist")
        try plist(["CFBundleIdentifier": "com.test.elsewhere"], to: "Documents/Elsewhere.app/Contents/Info.plist")
        try write(".lmstudio/models/model.gguf", size: 11_000_000)
        try write(".ssh/id_ed25519", size: 100)
        try write("Library/Caches/com.test.fake/blob", size: 5000)
        try write("Library/Preferences/com.test.fake.plist", size: 500)
        try write("Library/Application Support/Fake Tool/settings.json", size: 500)
        try write("Library/Application Support/LM Studio/Local Storage/data", size: 5000)
        try write("Library/Application Support/SomeTool/config.json", size: 500)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: home)
    }

    private func url(_ rel: String) -> URL { home.appendingPathComponent(rel) }
    private func write(_ rel: String, size: Int) throws { try Data(repeating: 1, count: size).write(to: url(rel)) }
    private func plist(_ dict: [String: String], to rel: String) throws {
        try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0).write(to: url(rel))
    }

    private func scanner(installedIDs: Set<String> = [], installedNames: Set<String> = []) -> DiskScanner {
        DiskScanner(home: home, running: RunningSoftware(), mountedImages: [],
                    isInstalled: { installedIDs.contains($0) },
                    isInstalledName: InstalledApps.nameMatcher(installed: installedNames))
    }

    // MARK: 1 – Hidden app & AI data

    func testHiddenDataShowsKnownFolderAndWhetherItsAppIsInstalled() {
        let gone = scanner().scan(Catalog.category(.hiddenData)).items
        XCTAssertEqual(gone.count, 1)
        XCTAssertEqual(gone.first?.url.lastPathComponent, ".lmstudio")
        XCTAssertTrue(gone.first?.note?.contains("not installed") == true)
        XCTAssertEqual(gone.first?.preselect, false)

        let used = scanner(installedNames: ["LM Studio"]).scan(Catalog.category(.hiddenData)).items
        XCTAssertTrue(used.first?.note?.hasPrefix("Used by LM Studio") == true)
    }

    func testHiddenFolderOfRunningAppIsReportedInUseWithTheAppToQuit() {
        var running = RunningSoftware(bundleIDs: ["ai.elementlabs.lmstudio"], appNames: ["LM Studio"])
        running.bundleIDsByName = ["lm studio": "ai.elementlabs.lmstudio"]
        let result = DiskScanner(home: home, running: running, mountedImages: [], isInstalled: { _ in true },
                                 isInstalledName: { _ in true }).scan(Catalog.category(.hiddenData))
        XCTAssertTrue(result.items.isEmpty)
        let skipped = result.skipped.first { $0.url.lastPathComponent == ".lmstudio" }
        XCTAssertEqual(skipped?.inUse, true)
        XCTAssertEqual(skipped?.blockingApps, ["ai.elementlabs.lmstudio"])
        XCTAssertGreaterThan(skipped?.size ?? 0, 10_000_000)
    }

    func testProtectedItemsAreNotReportedAsInUse() {
        let result = scanner().scan(Catalog.category(.userCaches))
        XCTAssertTrue(result.skipped.allSatisfy { !$0.inUse || !$0.reason.contains("Protected") })
    }

    func testOnlyListedHiddenFoldersAreAllowedAndOnlyAsAWhole() {
        let guardian = SafetyGuard(home: home)
        XCTAssertTrue(guardian.validate(url(".lmstudio"), for: .hiddenData).isAllowed)
        XCTAssertFalse(guardian.validate(url(".lmstudio/models"), for: .hiddenData).isAllowed)
        XCTAssertFalse(guardian.validate(url(".ssh"), for: .hiddenData).isAllowed)
        XCTAssertFalse(guardian.validate(url(".lmstudio"), for: .userCaches).isAllowed)
        XCTAssertFalse(guardian.validate(url(".lmstudio")).isAllowed)
    }

    // MARK: 2 – Leftovers by name

    func testPlainNamedAppDataOfRemovedAppIsALeftover() {
        let names = scanner(installedNames: ["Docker"]).scan(Catalog.category(.leftovers)).items.map(\.name)
        XCTAssertTrue(names.contains("LM Studio"))
        XCTAssertFalse(names.contains("Docker Desktop"), "belongs to the installed Docker app")
        XCTAssertFalse(names.contains("SomeTool"), "no evidence it is app data")
        XCTAssertFalse(names.contains("Fake Tool"))
    }

    func testPlainNamedFolderOfInstalledAppIsNotALeftover() {
        let names = scanner(installedNames: ["LM Studio", "Docker"]).scan(Catalog.category(.leftovers)).items.map(\.name)
        XCTAssertFalse(names.contains("LM Studio"))
    }

    func testNameMatcherNormalizesAndIsGenerous() {
        let isInstalled = InstalledApps.nameMatcher(installed: ["INAV Configurator", "Unity Hub", "Docker"])
        XCTAssertTrue(isInstalled("inav-configurator"))
        XCTAssertTrue(isInstalled("UnityHub"))
        XCTAssertTrue(isInstalled("Docker Desktop"))
        XCTAssertFalse(isInstalled("LM Studio"))
    }

    // MARK: 3 – Uninstaller

    func testUninstallerFindsOnlyExactMatches() throws {
        let app = try XCTUnwrap(Uninstaller.describe(url("Applications/Fake Tool.app")))
        let items = Uninstaller.relatedItems(for: app, otherApps: [], home: home, safety: SafetyGuard(home: home))
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.url.lastPathComponent, $0) })
        XCTAssertNotNil(byName["Fake Tool.app"])
        XCTAssertNotNil(byName["com.test.fake"])
        XCTAssertNotNil(byName["com.test.fake.ShipIt"])
        XCTAssertNotNil(byName["com.test.fake.plist"])
        XCTAssertNotNil(byName["Fake Tool"])
        XCTAssertNil(byName["com.test.fakeother"], "similar identifier, different app")
        XCTAssertNil(byName["LM Studio"])
        XCTAssertEqual(byName["Fake Tool.app"]?.preselect, true)
        XCTAssertEqual(byName["com.test.fake"]?.preselect, true)
        XCTAssertEqual(byName["Fake Tool"]?.preselect, false, "app data is never selected automatically")
    }

    func testNameSharedWithAnotherAppIsNotUsed() throws {
        let app = try XCTUnwrap(Uninstaller.describe(url("Applications/Fake Tool.app")))
        let twin = InstalledApp(url: URL(fileURLWithPath: "/Applications/Other.app"), name: "Fake Tool",
                                bundleID: "com.other.fake", version: nil, folderNames: ["Fake Tool"])
        let names = Uninstaller.relatedItems(for: app, otherApps: [twin], home: home, safety: SafetyGuard(home: home))
            .map { $0.url.lastPathComponent }
        XCTAssertFalse(names.contains("Fake Tool"))
        XCTAssertTrue(names.contains("com.test.fake"))
    }

    func testAppBundleGuard() {
        let guardian = SafetyGuard(home: home)
        XCTAssertTrue(guardian.validateAppBundle(url("Applications/Fake Tool.app")).isAllowed)
        XCTAssertFalse(guardian.validateAppBundle(url("Applications/Apple Thing.app")).isAllowed)
        XCTAssertFalse(guardian.validateAppBundle(url("Documents/Elsewhere.app")).isAllowed)
        XCTAssertFalse(guardian.validateAppBundle(URL(fileURLWithPath: "/System/Applications/Calculator.app")).isAllowed)
        XCTAssertFalse(guardian.validateAppBundle(url("Library/Caches/com.test.fake")).isAllowed)
        let excluded = SafetyGuard(home: home, exclusions: [url("Applications/Fake Tool.app").path])
        XCTAssertFalse(excluded.validateAppBundle(url("Applications/Fake Tool.app")).isAllowed)
    }

    func testNothingIsRemovedWhileTheAppRuns() throws {
        let app = try XCTUnwrap(Uninstaller.describe(url("Applications/Fake Tool.app")))
        let items = Uninstaller.relatedItems(for: app, otherApps: [], home: home, safety: SafetyGuard(home: home))
        let outcome = Cleaner(home: home).clean(items, mode: .moveToTrash, running: RunningSoftware(bundleIDs: ["com.test.fake"]))
        XCTAssertTrue(outcome.removedIDs.isEmpty)
        XCTAssertEqual(outcome.failures.count, items.count)
        XCTAssertTrue(fm.fileExists(atPath: url("Applications/Fake Tool.app").path))
        XCTAssertTrue(fm.fileExists(atPath: url("Library/Caches/com.test.fake").path))
    }

    func testInstalledAppsNeverListsAppleApps() {
        XCTAssertFalse(Uninstaller.installedApps(home: home).contains { $0.bundleID.lowercased().hasPrefix("com.apple.") })
        XCTAssertTrue(Uninstaller.installedApps(home: home).contains { $0.bundleID == "com.test.fake" })
    }
}
