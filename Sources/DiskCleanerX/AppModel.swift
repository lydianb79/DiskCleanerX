import SwiftUI
import CleanerCore

enum Pane: Hashable {
    case overview
    case category(CategoryID)
    case spaceLens
    case systemData
    case uninstaller
    case history
}

enum SettingsKey {
    static let removalMode = "removalMode"
    static let oldDownloadsDays = "oldDownloadsDays"
    static let recentHours = "recentHours"
    static let largeFileMB = "largeFileMB"
    static let exclusions = "exclusions"
    static let showMenuBar = "showMenuBar"
    static let notifyLowSpace = "notifyLowSpace"
    static let lowSpaceGB = "lowSpaceGB"
}

/// DiskCleanerX used to be called MacCleaner (app ID local.maccleaner.app). On the first launch it takes over
/// MacCleaner's settings – most importantly the exclusions – and its History and log.
enum LegacySettings {
    static let oldBundleID = "local.maccleaner.app"
    static let doneKey = "migratedFromMacCleaner"
    static let keys = [SettingsKey.removalMode, SettingsKey.oldDownloadsDays, SettingsKey.recentHours,
                       SettingsKey.largeFileMB, SettingsKey.exclusions, SettingsKey.showMenuBar,
                       SettingsKey.notifyLowSpace, SettingsKey.lowSpaceGB, "didShowWelcome", "hideFullDiskAccessBanner"]

    static func migrate() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        if let old = UserDefaults(suiteName: oldBundleID) {
            for key in keys where defaults.object(forKey: key) == nil {
                if let value = old.persistentDomain(forName: oldBundleID)?[key] { defaults.set(value, forKey: key) }
            }
        }
        LegacyData.migrateLogs(home: FileManager.default.homeDirectoryForCurrentUser)
        defaults.set(true, forKey: doneKey)
    }
}

enum SelectionState { case none, some, all }

enum CategoryScanState: Equatable {
    case waiting
    case scanning(since: Date)
    case done
}

/// Shared flag so long-running background work can stop early.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}

/// Runs blocking file-system work on a GCD queue instead of Swift's small cooperative thread pool.
func runBlocking<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var pane: Pane? = .overview
    @Published var results: [CategoryID: CategoryResult] = [:]
    @Published var selection: Set<String> = []
    @Published var isScanning = false
    @Published var scanStates: [CategoryID: CategoryScanState] = [:]
    @Published var filesScanned = 0
    @Published var permissionWaitCategories: [CategoryID] = []
    @Published var hasScanned = false
    @Published var isCleaning = false
    @Published var cleanProgress: Double = 0
    @Published var disk = DiskInfo.current()
    @Published var outcome: CleanOutcome?
    @Published var showConfirm = false
    /// A folder Space Lens should open next (set from the System Data screen).
    @Published var spaceLensRequest: String?
    /// What the last clean moved to the Trash, so it can be emptied from there in one step.
    @Published var lastTrashed: [(url: URL, size: Int64)] = []

    private var counters: [CategoryID: ScanCounter] = [:]
    private var cancelFlag = CancelFlag()
    private var ticker: Timer?

    init() {
        UserDefaults.standard.register(defaults: [
            SettingsKey.removalMode: RemovalMode.moveToTrash.rawValue,
            SettingsKey.oldDownloadsDays: 90,
            SettingsKey.recentHours: 24,
            SettingsKey.largeFileMB: 500,
            SettingsKey.showMenuBar: true,
            SettingsKey.notifyLowSpace: false,
            SettingsKey.lowSpaceGB: 20,
        ])
        // Full Disk Access doesn't change during a scan – check it at launch and whenever the user comes
        // back to DiskCleanerX (e.g. after changing it in System Settings).
        hasFullDiskAccess = SpaceLens.hasFullDiskAccess()
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.hasFullDiskAccess = SpaceLens.hasFullDiskAccess() }
        }
    }

    /// Whether DiskCleanerX may read folders macOS reserves for Full Disk Access (Trash, Mail, Messages …).
    @Published var hasFullDiskAccess = false
    private var activationObserver: NSObjectProtocol?

    var removalMode: RemovalMode {
        RemovalMode(rawValue: UserDefaults.standard.string(forKey: SettingsKey.removalMode) ?? "") ?? .moveToTrash
    }

    var exclusions: [String] { UserDefaults.standard.stringArray(forKey: SettingsKey.exclusions) ?? [] }

    // MARK: Derived values

    var allItems: [CleanItem] { Catalog.all.flatMap { results[$0.id]?.items ?? [] } }
    var selectedItems: [CleanItem] { allItems.filter { selection.contains($0.id) } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var foundBytes: Int64 { allItems.reduce(0) { $0 + $1.size } }
    var needsFullDiskAccess: Bool { !hasFullDiskAccess }
    var scanningTitles: [String] {
        Catalog.all.filter { if case .scanning = scanStates[$0.id] { return true }; return false }.map(\.title)
    }

    func isScanning(_ id: CategoryID) -> Bool {
        if case .scanning = scanStates[id] { return true }
        return false
    }

    func items(_ id: CategoryID) -> [CleanItem] { results[id]?.items ?? [] }

    func selectedBytes(_ id: CategoryID) -> Int64 {
        items(id).filter { selection.contains($0.id) }.reduce(0) { $0 + $1.size }
    }

    func selectionState(_ id: CategoryID) -> SelectionState {
        let ids = items(id).map(\.id)
        let count = ids.filter { selection.contains($0) }.count
        if count == 0 { return .none }
        return count == ids.count ? .all : .some
    }

    func toggleCategory(_ id: CategoryID) {
        let ids = items(id).map(\.id)
        if selectionState(id) == .all { selection.subtract(ids) } else { selection.formUnion(ids) }
    }

    func setCategory(_ id: CategoryID, selected: Bool) {
        let ids = items(id).map(\.id)
        if selected { selection.formUnion(ids) } else { selection.subtract(ids) }
    }

    func binding(for item: CleanItem) -> Binding<Bool> {
        Binding(get: { self.selection.contains(item.id) },
                set: { if $0 { self.selection.insert(item.id) } else { self.selection.remove(item.id) } })
    }

    // MARK: Scanning

    func scan() {
        guard !isScanning, !isCleaning else { return }
        isScanning = true
        results = [:]
        selection = []
        filesScanned = 0
        permissionWaitCategories = []
        disk = .current()
        let flag = CancelFlag()
        cancelFlag = flag
        counters = Dictionary(uniqueKeysWithValues: Catalog.all.map { ($0.id, ScanCounter()) })
        scanStates = Dictionary(uniqueKeysWithValues: Catalog.all.map { ($0.id, CategoryScanState.waiting) })

        let options = scanOptions
        startTicker()

        Task {
            let scanner = await runBlocking { DiskScanner(running: RunningSoftware.current(), options: options) }
            await withTaskGroup(of: (CategoryID, CategoryResult).self) { group in
                for category in Catalog.all {
                    let counter = counters[category.id]!
                    scanStates[category.id] = .scanning(since: Date())
                    group.addTask {
                        let result = await runBlocking {
                            scanner.scan(category, counter: counter, isCancelled: { flag.isCancelled })
                        }
                        return (category.id, result)
                    }
                }
                for await (id, result) in group {
                    scanStates[id] = .done
                    guard !flag.isCancelled else { continue }
                    results[id] = result
                    selection.formUnion(result.items.filter(\.preselect).map(\.id))
                }
            }
            stopTicker()
            isScanning = false
            hasScanned = true
            permissionWaitCategories = []
        }
    }

    var scanOptions: ScanOptions {
        let defaults = UserDefaults.standard
        return ScanOptions(
            recentWindow: Double(max(defaults.integer(forKey: SettingsKey.recentHours), 1)) * 3600,
            oldDownloadsDays: max(defaults.integer(forKey: SettingsKey.oldDownloadsDays), 1),
            largeFileBytes: Int64(max(defaults.integer(forKey: SettingsKey.largeFileMB), 50)) * 1_000_000,
            exclusions: exclusions)
    }

    /// Scans a single category again and replaces its results and selection.
    func rescan(_ id: CategoryID) async {
        guard !isScanning, !isCleaning else { return }
        let category = Catalog.category(id)
        let options = scanOptions
        let counter = ScanCounter()
        scanStates[id] = .scanning(since: Date())
        let result = await runBlocking {
            DiskScanner(running: RunningSoftware.current(), options: options).scan(category, counter: counter)
        }
        selection.subtract(items(id).map(\.id))
        results[id] = result
        selection.formUnion(result.items.filter(\.preselect).map(\.id))
        scanStates[id] = .done
    }

    // MARK: Quick Clean (menu bar)

    enum QuickCleanState: Equatable {
        case idle
        case scanning
        case ready(bytes: Int64, count: Int, summary: String)
        case cleaning
        case done(String)
    }

    @Published var quickClean: QuickCleanState = .idle
    private var quickItems: [CleanItem] = []

    /// Scans only the regenerable categories and keeps exactly what a normal scan would select automatically.
    /// Personal files and the Trash are never part of Quick Clean.
    func quickScan() {
        guard quickClean == .idle || isDone, !isScanning, !isCleaning else { return }
        quickClean = .scanning
        let options = scanOptions
        let categories = Catalog.all.filter { !$0.personal && $0.kind != .trash }
        Task {
            let items = await runBlocking { () -> [CleanItem] in
                let scanner = DiskScanner(running: RunningSoftware.current(), options: options)
                var found = [[CleanItem]](repeating: [], count: categories.count)
                let lock = NSLock()
                DispatchQueue.concurrentPerform(iterations: categories.count) { i in
                    let selected = scanner.scan(categories[i]).items.filter(\.preselect)
                    lock.lock(); found[i] = selected; lock.unlock()
                }
                return found.flatMap { $0 }
            }
            quickItems = items
            let bytes = items.reduce(0) { $0 + $1.size }
            let byCategory = Dictionary(grouping: items, by: \.category)
                .map { (Catalog.category($0.key).title, $0.value.reduce(Int64(0)) { $0 + $1.size }) }
                .sorted { $0.1 > $1.1 }.prefix(3)
                .map { "\($0.0) \($0.1.formattedBytes)" }.joined(separator: ", ")
            quickClean = items.isEmpty ? .done("Nothing to clean right now – your Mac is tidy.")
                                       : .ready(bytes: bytes, count: items.count, summary: byCategory)
        }
    }

    func quickCleanConfirm() {
        guard case .ready = quickClean, !isScanning, !isCleaning else { return }
        let items = quickItems
        let mode = removalMode
        let exclusions = exclusions
        quickClean = .cleaning
        Task {
            let outcome = await runBlocking {
                Cleaner(exclusions: exclusions).clean(items, mode: mode, running: RunningSoftware.current())
            }
            quickItems = []
            disk = .current()
            var parts: [String] = []
            if outcome.deletedBytes > 0 { parts.append("\(outcome.deletedBytes.formattedBytes) freed") }
            if outcome.trashedBytes > 0 { parts.append("\(outcome.trashedBytes.formattedBytes) moved to the Trash") }
            if !outcome.failures.isEmpty { parts.append("\(outcome.failures.count) skipped") }
            lastTrashed = outcome.trashed
            quickClean = .done(parts.isEmpty ? "Nothing was removed." : parts.joined(separator: " · "))
            if hasScanned {   // results shown in the window are out of date now
                for id in Array(results.keys) { results[id]?.items.removeAll { outcome.removedIDs.contains($0.id) } }
                selection.subtract(outcome.removedIDs)
            }
        }
    }

    func quickCleanReset() { quickClean = .idle; quickItems = [] }

    private var isDone: Bool { if case .done = quickClean { return true }; return false }

    // MARK: Items in use

    @Published var quitting: Set<CategoryID> = []
    @Published var quitMessages: [CategoryID: String] = [:]

    /// Apps that must never be quit from DiskCleanerX.
    static let neverQuit: Set<String> = ["com.apple.finder", "com.apple.dock", "com.apple.loginwindow",
                                         "com.apple.systemuiserver", "com.diskcleanerx.app"]

    func inUseItems(_ id: CategoryID) -> [SkippedItem] { results[id]?.skipped.filter(\.inUse) ?? [] }
    func inUseBytes(_ id: CategoryID) -> Int64 { inUseItems(id).reduce(0) { $0 + ($1.size ?? 0) } }

    /// Running apps that can be asked to quit for these bundle IDs.
    func quittableApps(_ bundleIDs: [String]) -> [NSRunningApplication] {
        let ids = Set(bundleIDs.map { $0.lowercased() }).subtracting(Self.neverQuit)
        return NSWorkspace.shared.runningApplications.filter { app in
            guard let id = app.bundleIdentifier?.lowercased() else { return false }
            return ids.contains(id) && app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
    }

    /// Asks the apps to quit normally (they may ask to save), waits for them, then scans the category again.
    func quitAndRescan(_ bundleIDs: [String], category: CategoryID) {
        let apps = quittableApps(bundleIDs)
        guard !quitting.contains(category), !apps.isEmpty else { return }
        quitting.insert(category)
        quitMessages[category] = nil
        apps.forEach { $0.terminate() }
        Task {
            let deadline = Date().addingTimeInterval(60)
            while Date() < deadline, apps.contains(where: { !$0.isTerminated }) {
                try? await Task.sleep(for: .milliseconds(500))
            }
            if apps.contains(where: { !$0.isTerminated }) {
                let names = apps.compactMap(\.localizedName).joined(separator: ", ")
                quitMessages[category] = "\(names) did not quit – it may be waiting for you to save or confirm something."
            } else {
                try? await Task.sleep(for: .seconds(1))   // helper processes exit a moment later
                await rescan(category)
            }
            quitting.remove(category)
        }
    }

    // MARK: Docker Desktop

    @Published var dockerStarting = false
    @Published var dockerStartMessage: String?

    var dockerNotRunning: Bool { results[.toolCleanups]?.notice == .dockerNotRunning }

    /// Opens Docker Desktop, waits until its engine answers, then scans Developer Tool Cleanups again.
    func startDockerAndRescan() {
        guard !dockerStarting, let app = ToolCleanups.dockerDesktopURL else { return }
        dockerStarting = true
        dockerStartMessage = nil
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, _ in }
        Task {
            let deadline = Date().addingTimeInterval(180)
            var running = false
            while Date() < deadline {
                if await runBlocking({ ToolCleanups.isDockerRunning() }) { running = true; break }
                try? await Task.sleep(for: .seconds(2))
            }
            if running {
                await rescan(.toolCleanups)
            } else {
                dockerStartMessage = "Docker Desktop did not start within 3 minutes. Open it yourself, then click Scan Again."
            }
            dockerStarting = false
        }
    }

    func cancelScan() {
        cancelFlag.cancel()
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
        tick()
    }

    private func tick() {
        filesScanned = counters.values.reduce(0) { $0 + $1.count }
        // A category that reads a privacy-protected folder and has not looked at a single file after a few
        // seconds is almost certainly waiting for the user to answer a macOS permission dialog.
        permissionWaitCategories = Catalog.all.filter { category in
            guard category.touchesPrivacyProtectedFolders,
                  case .scanning(let since) = scanStates[category.id] ?? .done else { return false }
            return Date().timeIntervalSince(since) > 3 && (counters[category.id]?.count ?? 0) == 0
        }.map(\.id)
    }

    // MARK: Cleaning

    func clean() {
        let items = selectedItems
        guard !items.isEmpty, !isCleaning, !isScanning else { return }
        let mode = removalMode
        let exclusions = exclusions
        isCleaning = true
        cleanProgress = 0
        Task {
            let outcome = await runBlocking {
                Cleaner(exclusions: exclusions).clean(items, mode: mode, running: RunningSoftware.current()) { value in
                    Task { @MainActor in self.cleanProgress = value }
                }
            }
            for id in Array(results.keys) {
                results[id]?.items.removeAll { outcome.removedIDs.contains($0.id) }
            }
            selection.subtract(outcome.removedIDs)
            lastTrashed = outcome.trashed
            isCleaning = false
            disk = .current()
            self.outcome = outcome
        }
    }

    /// Permanently deletes only what the last clean moved to the Trash.
    func emptyLastTrashed() async -> (freed: Int64, failures: [CleanOutcome.Failure]) {
        let trashed = lastTrashed
        let exclusions = exclusions
        let result = await runBlocking { Cleaner(exclusions: exclusions).emptyFromTrash(trashed) }
        lastTrashed = []
        disk = .current()
        return result
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
