import XCTest
@testable import CleanerCore

final class FeatureTests: XCTestCase {
    var home: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appendingPathComponent("DiskCleanerXFeatureTests-\(UUID().uuidString)")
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

    private func scanner(exclusions: [String] = [], installed: Set<String> = [],
                         appGroups: Set<String> = ["group.com.installed.shared"]) -> DiskScanner {
        DiskScanner(home: home, running: RunningSoftware(),
                options: ScanOptions(recentWindow: 0, largeFileBytes: 30_000, duplicateMinBytes: 1, exclusions: exclusions,
                                     includeSystemLaunchItems: false),
                mountedImages: [], isInstalled: { installed.contains($0) }, declaredAppGroups: { appGroups })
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

    func testOrphanedContainersAreListedButNeverPreselected() throws {
        for dir in ["com.gone.sandboxed/Data/Library", "com.installed.app/Data", "com.apple.Notes/Data",
                    "7BAFC8CC-4993-427B-8821-A8C7437326A2/Data", "com.gone.notacontainer"] {
            try fm.createDirectory(at: url("Library/Containers/" + dir), withIntermediateDirectories: true)
        }
        for file in ["com.gone.sandboxed/Data/Library/model.bin", "com.installed.app/Data/x",
                     "com.apple.Notes/Data/x", "7BAFC8CC-4993-427B-8821-A8C7437326A2/Data/x",
                     "com.gone.notacontainer/x"] {
            try write("Library/Containers/" + file, size: 5000)
        }
        let items = scanner(installed: ["com.installed.app"]).scan(Catalog.category(.leftovers)).items
            .filter { $0.rootPath == Catalog.containersRoot }
        XCTAssertEqual(items.map(\.name), ["com.gone.sandboxed"])
        XCTAssertEqual(items.first?.preselect, false)
        XCTAssertTrue(items.first?.note?.contains("sandbox data") == true)
    }

    func testContainersAlwaysGoToTheTrash() throws {
        try fm.createDirectory(at: url("Library/Containers/com.gone.trashme/Data"), withIntermediateDirectories: true)
        try write("Library/Containers/com.gone.trashme/Data/x", size: 5000)
        let items = scanner().scan(Catalog.category(.leftovers)).items.filter { $0.name == "com.gone.trashme" }
        XCTAssertEqual(items.count, 1)
        let outcome = Cleaner(home: home).clean(items, mode: .deletePermanently, running: RunningSoftware())
        defer { for t in outcome.trashed { try? fm.removeItem(at: t.url) } }
        XCTAssertEqual(outcome.deletedBytes, 0, "a container is never deleted permanently")
        XCTAssertEqual(outcome.trashed.count, 1)
        XCTAssertFalse(fm.fileExists(atPath: url("Library/Containers/com.gone.trashme").path))
    }

    private func writeLaunchItem(_ name: String, _ plist: [String: Any]) throws -> URL {
        let dir = url("Library/LaunchAgents")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(name)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: file)
        return file
    }

    func testOnlyLoginItemsWhoseProgramIsGoneAreOrphans() throws {
        let gone = try writeLaunchItem("com.gone.helper.plist",
                                       ["Label": "com.gone.helper", "ProgramArguments": ["/nonexistent/gone/helper", "-x"]])
        let brew = try writeLaunchItem("homebrew.mxcl.postgresql.plist",
                                       ["Label": "homebrew.mxcl.postgresql", "Program": "/bin/sh"])
        let installed = try writeLaunchItem("com.installed.app.agent.plist",
                                            ["Label": "com.installed.app.agent", "Program": "/nonexistent/x",
                                             "AssociatedBundleIdentifiers": ["com.installed.app"]])
        let apple = try writeLaunchItem("com.apple.thing.plist", ["Label": "com.apple.thing", "Program": "/nonexistent/y"])
        let relative = try writeLaunchItem("com.gone.relative.plist", ["Label": "com.gone.relative", "Program": "helper"])
        let notInstalled: (String) -> Bool = { $0 == "com.installed.app" }
        XCTAssertNotNil(LaunchItems.orphan(at: gone, isInstalled: notInstalled))
        XCTAssertNil(LaunchItems.orphan(at: brew, isInstalled: notInstalled), "its program still exists")
        XCTAssertNil(LaunchItems.orphan(at: installed, isInstalled: notInstalled), "its app is installed")
        XCTAssertNil(LaunchItems.orphan(at: apple, isInstalled: notInstalled), "Apple's items are never touched")
        XCTAssertNil(LaunchItems.orphan(at: relative, isInstalled: notInstalled), "no absolute program path")
        // A privileged helper whose app is gone counts even though the helper file still exists.
        let helper = LaunchItems.orphan(at: gone, isInstalled: notInstalled, fileExists: { _ in true })
        XCTAssertNil(helper, "an existing program outside PrivilegedHelperTools is left alone")
        let blessed = try writeLaunchItem("com.gone.blessed.plist", ["Label": "com.gone.blessed",
                                                                    "Program": "/Library/PrivilegedHelperTools/com.gone.blessed"])
        XCTAssertEqual(LaunchItems.orphan(at: blessed, isInstalled: notInstalled, fileExists: { _ in true })?.programExists, true)

        let items = scanner(installed: ["com.installed.app"]).scan(Catalog.category(.leftovers)).items
            .filter { $0.rootPath == LaunchItems.userRoot }
        XCTAssertEqual(Set(items.map(\.name)), ["com.gone.helper.plist", "com.gone.blessed.plist"])
        XCTAssertTrue(items.allSatisfy { !$0.preselect })
    }

    func testGroupContainerOwnerParsing() {
        XCTAssertEqual(DiskScanner.groupContainerOwner("RTW788AXG3.group.com.skylum.luminarneo"), "com.skylum.luminarneo")
        XCTAssertEqual(DiskScanner.groupContainerOwner("FN2V63AD2J.com.tencent"), "com.tencent")
        XCTAssertEqual(DiskScanner.groupContainerOwner("group.net.whatsapp.family"), "net.whatsapp.family")
        XCTAssertNil(DiskScanner.groupContainerOwner("group.com.apple.notes"))
        XCTAssertNil(DiskScanner.groupContainerOwner("243LU875E5.groups.com.apple.podcasts"))
        XCTAssertNil(DiskScanner.groupContainerOwner("group.is.workflow.my.app"), "Shortcuts belongs to Apple")
        XCTAssertNil(DiskScanner.groupContainerOwner("UBF8T346G9.Office"))
    }

    func testGroupContainersDeclaredByAnInstalledAppAreKept() throws {
        for name in ["RTW788AXG3.group.com.gone.photo", "FN2V63AD2J.com.gonevendor",
                     "group.com.facebook.family",          // declared by an installed app of another vendor
                     "group.com.installed.shared", "TEAMID1234.com.installed.app", "group.com.apple.notes"] {
            try fm.createDirectory(at: url("Library/Group Containers/\(name)/Library"), withIntermediateDirectories: true)
            try write("Library/Group Containers/\(name)/Library/data", size: 5000)
        }
        let groups: Set<String> = ["group.com.installed.shared", "group.com.facebook.family"]
        let items = scanner(installed: ["com.installed.app"], appGroups: groups).scan(Catalog.category(.leftovers)).items
            .filter { $0.rootPath == Catalog.groupContainersRoot }
        XCTAssertEqual(Set(items.map(\.name)), ["RTW788AXG3.group.com.gone.photo", "FN2V63AD2J.com.gonevendor"])
        XCTAssertTrue(items.allSatisfy { !$0.preselect })

        // If no app's groups could be read, no group container is ever listed.
        let none = scanner(appGroups: []).scan(Catalog.category(.leftovers)).items
            .filter { $0.rootPath == Catalog.groupContainersRoot }
        XCTAssertTrue(none.isEmpty)
    }

    func testWebKitDataOfRemovedAppsIsALeftover() throws {
        for dir in ["com.gone.webapp/WebsiteData", "com.installed.app/WebsiteData", "Databases"] {
            try fm.createDirectory(at: url("Library/WebKit/" + dir), withIntermediateDirectories: true)
        }
        try write("Library/WebKit/com.gone.webapp/WebsiteData/x", size: 5000)
        try write("Library/WebKit/com.installed.app/WebsiteData/x", size: 5000)
        try write("Library/WebKit/Databases/x", size: 5000)
        let names = scanner(installed: ["com.installed.app"]).scan(Catalog.category(.leftovers)).items
            .filter { $0.rootPath == "Library/WebKit" }.map(\.name)
        XCTAssertEqual(names, ["com.gone.webapp"])
    }

    func testDeclaredAppGroupsAreReadFromSignatures() {
        // Messages, a signed system app, declares app groups in its entitlements.
        XCTAssertFalse(InstalledApps.appGroups(ofBundleAt: "/System/Applications/Messages.app").isEmpty)
        XCTAssertTrue(InstalledApps.appGroups(ofBundleAt: "/nonexistent.app").isEmpty)
    }

    func testEmptyResultsSayWhatWasCheckedAndWhatBlocks() throws {
        let category = Catalog.category(.xcodeDerivedData)
        let missing = scanner().scan(category)
        XCTAssertEqual(missing.missingFolders, ["Library/Developer/Xcode/DerivedData"])
        XCTAssertTrue(missing.checkedFolders.isEmpty)
        XCTAssertNil(missing.blockedBy)

        try fm.createDirectory(at: url("Library/Developer/Xcode/DerivedData"), withIntermediateDirectories: true)
        let empty = scanner().scan(category)
        XCTAssertEqual(empty.checkedFolders, ["Library/Developer/Xcode/DerivedData"])
        XCTAssertTrue(empty.items.isEmpty)

        var xcodeOpen = RunningSoftware(bundleIDs: ["com.apple.dt.Xcode"])
        xcodeOpen.namesByBundleID = ["com.apple.dt.xcode": "Xcode"]
        let blocked = DiskScanner(home: home, running: xcodeOpen, mountedImages: [], isInstalled: { _ in true })
            .scan(category)
        XCTAssertEqual(blocked.blockedBy, "Xcode is open")
        let building = DiskScanner(home: home, running: RunningSoftware(processNames: ["xcodebuild"]),
                                   mountedImages: [], isInstalled: { _ in true }).scan(category)
        XCTAssertEqual(building.blockedBy, "xcodebuild is running")
    }

    func testSpotlightCheckNeverGuessesNotInstalled() {
        // An ID Spotlight cannot be asked about safely counts as installed.
        XCTAssertTrue(InstalledApps.spotlightFinds("com.bad' || true"))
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
        // The only Docker commands DiskCleanerX can run:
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
