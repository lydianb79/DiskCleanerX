import AppKit
import CryptoKit

public struct CleanItem: Sendable, Identifiable, Hashable {
    public var id: String { action.map { "tool:" + $0.id } ?? url.path }
    public let url: URL
    public let category: CategoryID
    public let rootPath: String
    public let size: Int64
    public let lastModified: Date?
    public let note: String?
    public let preselect: Bool
    /// For duplicates: the copy that is kept. Removal is refused unless it still exists with the same size.
    public let keepPath: String?
    /// For tool cleanups: the command to run instead of deleting `url`.
    public let action: ToolAction?
    /// For the uninstaller: the app these files belong to (removal is refused while it runs).
    public let ownerBundleID: String?
    private let displayName: String?

    public var name: String { displayName ?? url.lastPathComponent }

    public init(url: URL, category: CategoryID, rootPath: String, size: Int64, lastModified: Date?,
                note: String?, preselect: Bool, keepPath: String? = nil, displayName: String? = nil,
                action: ToolAction? = nil, ownerBundleID: String? = nil) {
        self.ownerBundleID = ownerBundleID
        self.url = url
        self.category = category
        self.rootPath = rootPath
        self.size = size
        self.lastModified = lastModified
        self.note = note
        self.preselect = preselect
        self.keepPath = keepPath
        self.displayName = displayName
        self.action = action
    }
}

public struct SkippedItem: Sendable, Identifiable, Hashable {
    public var id: String { url.path + "|" + name }
    public let url: URL
    public let size: Int64?
    public let reason: String
    /// Skipped only because something is running right now (not because it is protected).
    public let inUse: Bool
    /// Running apps (bundle IDs) that block this item – quitting them makes it cleanable.
    public let blockingApps: [String]
    /// Outside the home folder (e.g. /Library/LaunchDaemons): only an administrator can remove it.
    public let needsAdmin: Bool
    private let displayName: String?

    public var name: String { displayName ?? url.lastPathComponent }

    public init(url: URL, size: Int64?, reason: String, displayName: String? = nil,
                inUse: Bool = false, blockingApps: [String] = [], needsAdmin: Bool = false) {
        self.inUse = inUse
        self.needsAdmin = needsAdmin
        self.blockingApps = blockingApps
        self.url = url
        self.size = size
        self.reason = reason
        self.displayName = displayName
    }
}

/// Something the user can do to unlock more of a category.
public enum CategoryNotice: String, Sendable {
    /// Docker Desktop is installed but not running, so its cache cannot be measured or cleared.
    case dockerNotRunning
}

public struct CategoryResult: Sendable {
    public let category: CategoryID
    public var notice: CategoryNotice?
    public var items: [CleanItem] = []
    public var skipped: [SkippedItem] = []
    /// macOS refused to let us read a location (usually needs Full Disk Access).
    public var accessDenied = false
    /// Folders (relative to home) that were looked into, and those that don't exist on this Mac –
    /// so an empty result can say what was actually checked.
    public var checkedFolders: [String] = []
    public var missingFolders: [String] = []
    /// Set while something that blocks this category is running ("Xcode is open").
    public var blockedBy: String?

    public init(category: CategoryID) { self.category = category }

    public var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
}

public struct ScanOptions: Sendable {
    /// Items changed within this window are listed but never pre-selected.
    public var recentWindow: TimeInterval
    /// Minimum age for "Old Downloads".
    public var oldDownloadsDays: Int
    /// Minimum size for "Large Files".
    public var largeFileBytes: Int64
    /// Files smaller than this are not compared for duplicates.
    public var duplicateMinBytes: Int64
    /// Absolute paths the user never wants touched.
    public var exclusions: [String]
    /// Also report orphaned login items and services in /Library (read-only; they need an administrator).
    public var includeSystemLaunchItems: Bool

    public init(recentWindow: TimeInterval = 24 * 3600, oldDownloadsDays: Int = 90,
                largeFileBytes: Int64 = 500_000_000, duplicateMinBytes: Int64 = 1_000_000, exclusions: [String] = [],
                includeSystemLaunchItems: Bool = true) {
        self.includeSystemLaunchItems = includeSystemLaunchItems
        self.recentWindow = recentWindow
        self.oldDownloadsDays = oldDownloadsDays
        self.largeFileBytes = largeFileBytes
        self.duplicateMinBytes = duplicateMinBytes
        self.exclusions = exclusions
    }
}

/// Read-only: the scanner never modifies anything.
public struct DiskScanner: Sendable {
    public let home: URL
    public let safety: SafetyGuard
    public let running: RunningSoftware
    public let options: ScanOptions
    let mountedImages: Set<String>
    let now: Date
    let isInstalled: @Sendable (String) -> Bool
    let isInstalledName: @Sendable (String) -> Bool
    /// App groups (lowercased) declared by installed apps – only asked for when group containers are scanned.
    let declaredAppGroups: @Sendable () -> Set<String>

    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "xip"]
    static let partialDownloadExtensions: Set<String> = ["download", "crdownload", "part", "partial", "opdownload"]

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                running: RunningSoftware,
                options: ScanOptions = ScanOptions(),
                mountedImages: Set<String>? = nil,
                now: Date = Date(),
                isInstalled: (@Sendable (String) -> Bool)? = nil,
                isInstalledName: (@Sendable (String) -> Bool)? = nil,
                declaredAppGroups: (@Sendable () -> Set<String>)? = nil) {
        self.home = home
        self.safety = SafetyGuard(home: home, exclusions: options.exclusions)
        self.running = running
        self.options = options
        self.mountedImages = mountedImages ?? Shell.mountedImagePaths()
        self.now = now
        self.isInstalled = isInstalled ?? InstalledApps.matcher()
        self.isInstalledName = isInstalledName ?? InstalledApps.nameMatcher()
        self.declaredAppGroups = declaredAppGroups ?? { InstalledApps.declaredAppGroups() }
    }

    public func scan(_ category: CleanCategory, counter: ScanCounter = ScanCounter(),
                     isCancelled: @escaping () -> Bool = { false }) -> CategoryResult {
        switch category.kind {
        case .tools:
            return ToolCleanups.scan(home: home, running: running, counter: counter)
        case .largeFiles:
            return scanLargeFiles(category, counter: counter, isCancelled: isCancelled)
        case .duplicates:
            return scanDuplicates(category, counter: counter, isCancelled: isCancelled)
        case .hiddenData:
            return scanHiddenData(category, counter: counter)
        case .webCaches:
            return scanWebCaches(category, counter: counter)
        case .uninstall:
            return CategoryResult(category: category.id)   // filled by the uninstaller, not by a scan
        case .leftovers:
            var result = scanChildren(category, counter: counter, isCancelled: isCancelled)
            if options.includeSystemLaunchItems {
                result.skipped += LaunchItems.systemOrphans(isInstalled: isInstalled)
            }
            return result
        default:
            return scanChildren(category, counter: counter, isCancelled: isCancelled)
        }
    }

    // MARK: Direct children of each root

    private struct Candidate {
        let url: URL
        let root: ScanRoot
        let skipReason: String?
    }

    private func scanChildren(_ category: CleanCategory, counter: ScanCounter,
                              isCancelled: () -> Bool) -> CategoryResult {
        var result = CategoryResult(category: category.id)
        let fm = FileManager.default
        var candidates: [Candidate] = []
        let needsGroups = category.roots.contains { $0.relativePath == Catalog.groupContainersRoot }
        let appGroups = needsGroups ? declaredAppGroups() : []

        // 1. Cheap filtering (sequential).
        for root in category.roots {
            let rootURL = home.appendingPathComponent(root.relativePath, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: rootURL.path, isDirectory: &isDir), isDir.boolValue else {
                result.missingFolders.append(root.relativePath)
                continue
            }
            result.checkedFolders.append(root.relativePath)
            if result.blockedBy == nil { result.blockedBy = InUsePolicy.rootBlocker(root, running: running) }

            let children: [URL]
            do {
                children = try fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil, options: [])
            } catch {
                if Self.isPermissionError(error) { result.accessDenied = true }
                continue
            }

            for child in children {
                if isCancelled() { return result }
                let name = child.lastPathComponent
                let ext = child.pathExtension.lowercased()
                if name == ".DS_Store" || name == ".localized" { continue }
                if category.kind != .trash && name.hasPrefix(".") { continue }

                switch category.kind {
                case .installers where !Self.installerExtensions.contains(ext): continue
                case .oldDownloads where Self.installerExtensions.contains(ext): continue
                case .leftovers:
                    if root.relativePath == Catalog.groupContainersRoot {
                        guard Self.groupContainerIsOrphaned(name, declaredGroups: appGroups,
                                                            isInstalled: isInstalled) else { continue }
                    } else if root.relativePath == LaunchItems.userRoot {
                        guard LaunchItems.orphan(at: child, isInstalled: isInstalled) != nil else { continue }
                    } else if root.relativePath == Catalog.containersRoot {
                        // Only real containers (macOS creates a Data folder in each) whose ID no app,
                        // plug-in or extension on this Mac claims. Folders named by UUID are skipped.
                        guard Self.isContainer(child), let bundleID = Self.containerIdentifier(child),
                              !isInstalled(bundleID) else { continue }
                    } else if let bundleID = Self.bundleIdentifier(fromEntry: name) {
                        guard !isInstalled(bundleID) else { continue }
                    } else {
                        // Plain names ("LM Studio") only count with clear evidence: the folder has the typical
                        // structure of a web-based app, and no installed or running app carries that name.
                        guard root.relativePath == "Library/Application Support", !isInstalledName(name),
                              Self.looksLikeAppData(child) else { continue }
                    }
                default: break
                }

                if case .denied(let why) = safety.validate(child, for: category.id) {
                    if category.kind != .leftovers {
                        result.skipped.append(SkippedItem(url: child, size: nil, reason: why))
                    }
                    continue
                }
                if category.kind == .installers || category.kind == .oldDownloads {
                    if Self.partialDownloadExtensions.contains(ext) {
                        result.skipped.append(SkippedItem(url: child, size: nil, reason: "Download may still be in progress"))
                        continue
                    }
                    if mountedImages.contains(child.path.lowercased())
                        || mountedImages.contains(child.resolvingSymlinksInPath().path.lowercased()) {
                        result.skipped.append(SkippedItem(url: child, size: nil, reason: "Disk image is currently mounted"))
                        continue
                    }
                }
                let why = InUsePolicy.reason(entryName: name, root: root, running: running)
                candidates.append(Candidate(url: child, root: root, skipReason: why))
            }
        }

        // 2. Measuring (parallel – this is where the time goes).
        var measured = [(size: Int64, newest: Date?)](repeating: (0, nil), count: candidates.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: candidates.count) { i in
            guard !isCancelled() else { return }
            let m = Self.measure(candidates[i].url, counter: counter)
            lock.lock(); measured[i] = m; lock.unlock()
        }

        // 3. Building results.
        let relative = Self.relativeFormatter()
        for (candidate, m) in zip(candidates, measured) {
            let child = candidate.url
            if let why = candidate.skipReason {
                result.skipped.append(SkippedItem(url: child, size: m.size, reason: why, inUse: true,
                                                  blockingApps: InUsePolicy.blockingApps(entryName: child.lastPathComponent,
                                                                                         root: candidate.root, running: running)))
                continue
            }
            guard m.size > 0 else { continue }

            var preselect = category.preselect && candidate.root.preselect
            var note: String?
            switch category.kind {
            case .standard:
                if candidate.root.applyRecentRule, let newest = m.newest,
                   now.timeIntervalSince(newest) < options.recentWindow {
                    preselect = false
                    note = "Recently used – not selected automatically"
                }
            case .leftovers:
                if candidate.root.relativePath == Catalog.groupContainersRoot {
                    note = "No installed app uses this group – data the app shared with its extensions"
                } else if candidate.root.relativePath == LaunchItems.userRoot,
                   let orphan = LaunchItems.orphan(at: child, isInstalled: isInstalled) {
                    note = "Login item of an app that is no longer installed · \(orphan.explanation)"
                } else if candidate.root.relativePath == Catalog.containersRoot {
                    let id = Self.containerIdentifier(child) ?? child.lastPathComponent
                    note = "App not installed (\(id)) – its sandbox data, which may include documents and settings"
                } else if let id = Self.bundleIdentifier(fromEntry: child.lastPathComponent) {
                    note = "App not installed (\(id))"
                } else {
                    note = "No app named “\(child.lastPathComponent)” is installed"
                }
                if !preselect { note! += " – review before removing" }
            case .oldDownloads:
                let added = (try? child.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
                let changed = max(added ?? .distantPast, m.newest ?? .distantPast)
                guard now.timeIntervalSince(changed) > Double(options.oldDownloadsDays) * 86_400 else { continue }
                note = "Last changed \(relative.localizedString(for: changed, relativeTo: now))"
            case .installers:
                let added = (try? child.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
                if let date = added ?? m.newest {
                    note = "Downloaded \(relative.localizedString(for: date, relativeTo: now))"
                }
            default:
                break
            }
            result.items.append(CleanItem(url: child, category: category.id, rootPath: candidate.root.relativePath,
                                          size: m.size, lastModified: m.newest, note: note, preselect: preselect))
        }
        result.items.sort { $0.size > $1.size }
        result.skipped.sort { ($0.size ?? 0) > ($1.size ?? 0) }
        return result
    }

    /// Typical contents of a Chromium/Electron app's data folder – evidence that a plain-named folder belongs to an app.
    static let appDataMarkers: Set<String> = [
        "local storage", "session storage", "gpucache", "code cache", "cookies", "indexeddb", "blob_storage",
        "network", "crashpad", "dawncache", "dawnwebgpucache", "shared dictionary", "service worker", "preferences",
    ]

    static func looksLikeAppData(_ url: URL) -> Bool {
        let names = Set(((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).map { $0.lowercased() })
        return names.intersection(appDataMarkers).count >= 3
    }

    // MARK: Web caches inside Application Support

    /// Cache folders Chromium/Electron keep inside an app's data folder. Everything here is rebuilt on demand.
    public static let webCacheFolderNames = [
        "Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache", "GraphiteDawnCache",
        "ShaderCache", "GrShaderCache", "component_crx_cache", "extensions_crx_cache",
        "Service Worker/CacheStorage", "Service Worker/ScriptCache",
    ]

    private func scanWebCaches(_ category: CleanCategory, counter: ScanCounter) -> CategoryResult {
        var result = CategoryResult(category: category.id)
        guard let root = category.roots.first else { return result }
        let support = home.appendingPathComponent(root.relativePath)
        let fm = FileManager.default
        var candidates: [(app: String, url: URL)] = []
        for app in (try? fm.contentsOfDirectory(atPath: support.path)) ?? [] where !app.hasPrefix(".") {
            let appURL = support.appendingPathComponent(app)
            // Only folders that clearly are a web-based app's data – never an arbitrary folder named "Cache".
            guard Self.looksLikeAppData(appURL) else { continue }
            for name in Self.webCacheFolderNames {
                let url = appURL.appendingPathComponent(name)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue { candidates.append((app, url)) }
            }
        }
        var sizes = [Int64](repeating: 0, count: candidates.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: candidates.count) { i in
            let size = Self.measure(candidates[i].url, counter: counter).size
            lock.lock(); sizes[i] = size; lock.unlock()
        }
        for ((app, url), size) in zip(candidates, sizes) where size > 1_000_000 {
            let relative = String(url.path.dropFirst(support.path.count + app.count + 2))
            let label = "\(app)  ·  \(relative)"
            if case .denied(let why) = safety.validate(url, for: category.id) {
                result.skipped.append(SkippedItem(url: url, size: size, reason: why, displayName: label))
                continue
            }
            if let why = InUsePolicy.reason(entryName: app, root: root, running: running) {
                result.skipped.append(SkippedItem(url: url, size: size, reason: why, displayName: label, inUse: true,
                                                  blockingApps: InUsePolicy.blockingApps(entryName: app, root: root,
                                                                                         running: running)))
                continue
            }
            result.items.append(CleanItem(url: url, category: category.id, rootPath: root.relativePath, size: size,
                                          lastModified: nil, note: "Web cache of \(app) – rebuilt automatically",
                                          preselect: category.preselect, displayName: label))
        }
        result.items.sort { $0.size > $1.size }
        return result
    }

    // MARK: Hidden app & AI data

    private func scanHiddenData(_ category: CleanCategory, counter: ScanCounter) -> CategoryResult {
        var result = CategoryResult(category: category.id)
        let present = KnownDataFolders.all.filter {
            FileManager.default.fileExists(atPath: home.appendingPathComponent($0.path).path)
        }
        var sizes = [Int64](repeating: 0, count: present.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: present.count) { i in
            let size = Self.measure(home.appendingPathComponent(present[i].path), counter: counter).size
            lock.lock(); sizes[i] = size; lock.unlock()
        }
        for (folder, size) in zip(present, sizes) {
            let url = home.appendingPathComponent(folder.path)
            let label = "\(folder.title)  ·  ~/\(folder.path)"
            if case .denied(let why) = safety.validate(url, for: category.id) {
                result.skipped.append(SkippedItem(url: url, size: size, reason: why, displayName: label))
                continue
            }
            let root = ScanRoot(folder.path, blockingProcesses: folder.blockingProcesses,
                                blockingBundleIDs: folder.blockingBundleIDs)
            if let why = InUsePolicy.reason(entryName: "", root: root, running: running) {
                result.skipped.append(SkippedItem(url: url, size: size, reason: why, displayName: label, inUse: true,
                                                  blockingApps: InUsePolicy.blockingApps(entryName: "", root: root,
                                                                                         running: running)))
                continue
            }
            guard size >= 10_000_000 else { continue }
            let note: String
            switch folder.owner {
            case .app(let ids, let names):
                let installed = ids.contains(where: isInstalled) || names.contains(where: isInstalledName)
                let app = names.first ?? folder.title
                note = installed ? "Used by \(app) – \(folder.contents)"
                                 : "\(app) is not installed – leftover \(folder.contents)"
            case .tool(let executables):
                let installed = executables.contains { KnownDataFolders.toolExists($0, home: home) }
                note = installed ? "Used by \(executables[0]) – \(folder.contents)"
                                 : "\(executables[0]) not found – leftover \(folder.contents)"
            case .selfContained(let tool):
                note = "Removing it uninstalls \(tool) – \(folder.contents)"
            case .sharedCache:
                note = folder.contents.prefix(1).uppercased() + folder.contents.dropFirst()
            }
            result.items.append(CleanItem(url: url, category: category.id, rootPath: "", size: size, lastModified: nil,
                                          note: note, preselect: false, displayName: label))
        }
        result.items.sort { $0.size > $1.size }
        return result
    }

    /// "TEAMID.group.com.foo.bar" → "com.foo.bar". Nil for Apple's groups and anything that is not reverse-DNS.
    static func groupContainerOwner(_ name: String) -> String? {
        var id = name
        if id.range(of: #"^[A-Z0-9]{10}\."#, options: .regularExpression) != nil { id = String(id.dropFirst(11)) }
        for prefix in ["group.", "groups."] where id.lowercased().hasPrefix(prefix) { id = String(id.dropFirst(prefix.count)) }
        let lower = id.lowercased()
        // Apple's own groups, including the Shortcuts app's legacy "is.workflow" ones.
        guard !lower.hasPrefix("com.apple."), !lower.hasPrefix("is.workflow."),
              id.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9_-]+)+$"#, options: .regularExpression) != nil else { return nil }
        return id
    }

    /// A group container is a leftover only when no installed app declares the group in its signature
    /// **and** no app from that developer is installed. If no app's groups could be read, nothing counts.
    static func groupContainerIsOrphaned(_ name: String, declaredGroups: Set<String>,
                                         isInstalled: (String) -> Bool) -> Bool {
        guard !declaredGroups.isEmpty, let owner = groupContainerOwner(name) else { return false }
        let lower = name.lowercased(), ownerLower = owner.lowercased()
        if declaredGroups.contains(lower) { return false }
        if declaredGroups.contains(where: { $0.hasSuffix("." + ownerLower) || $0 == ownerLower }) { return false }
        // "com.tencent" names only the developer: the vendor rule decides ("any app from com.tencent?").
        let probe = owner.split(separator: ".").count >= 3 ? owner : owner + ".app"
        return !isInstalled(probe)
    }

    /// A sandbox container as macOS creates it: a folder holding a `Data` directory.
    static func isContainer(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.appendingPathComponent("Data").path, isDirectory: &isDir)
            && isDir.boolValue
    }

    /// The bundle ID a container belongs to: from its metadata when readable, otherwise from the folder name.
    /// Nil for anything that is not a third-party reverse-DNS ID (Apple's own containers are never listed).
    static func containerIdentifier(_ url: URL) -> String? {
        let metadata = url.appendingPathComponent(".com.apple.containermanagerd.metadata.plist")
        if let data = try? Data(contentsOf: metadata),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let id = plist["MCMMetadataIdentifier"] as? String {
            return bundleIdentifier(fromEntry: id)
        }
        return bundleIdentifier(fromEntry: url.lastPathComponent)
    }

    /// "com.foo.Bar" or "com.foo.Bar.savedState" → "com.foo.Bar"; anything that is not reverse-DNS → nil.
    static func bundleIdentifier(fromEntry name: String) -> String? {
        var id = name
        for suffix in [".savedState", ".savedstate", ".binarycookies"] where id.hasSuffix(suffix) {
            id = String(id.dropLast(suffix.count))
        }
        guard id.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9_-]+){2,}$"#, options: .regularExpression) != nil,
              !id.lowercased().hasPrefix("com.apple.") else { return nil }
        return id
    }

    // MARK: Personal files

    private struct PersonalFile {
        let url: URL
        let root: String
        let size: Int64          // allocated on disk
        let length: Int64        // logical length
        let modified: Date?
        let created: Date?
        let fileID: String?
    }

    static let personalKeys: [URLResourceKey] = [
        .isRegularFileKey, .isPackageKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileSizeKey,
        .contentModificationDateKey, .creationDateKey, .fileResourceIdentifierKey,
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
    ]

    /// Walks the personal folders without ever entering packages (apps, Photos/Music libraries, …).
    /// Generated or dependency folders – never looked into.
    static let skippedFolderNames: Set<String> = [
        "node_modules", "pods", "carthage", "vendor", "venv", ".venv", "__pycache__", "site-packages",
        "deriveddata", "build", ".build", "target", "dist", "out", "obj", "bin",
    ]
    /// Files or folders that mark a software project. Duplicates inside a project are part of it.
    static let projectMarkers: Set<String> = [
        ".git", ".svn", ".hg", "package.swift", "package.json", "cargo.toml", "go.mod", "pom.xml", "build.gradle",
        "build.gradle.kts", "cmakelists.txt", "makefile", "pyproject.toml", "setup.py", "requirements.txt", "gemfile",
        "composer.json", "projectsettings", "project.godot", "podfile",
    ]
    static let projectMarkerExtensions: Set<String> = ["xcodeproj", "xcworkspace", "sln", "uproject", "csproj"]

    static func isProjectFolder(_ url: URL) -> Bool {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return false }
        return names.contains { name in
            let lower = name.lowercased()
            return projectMarkers.contains(lower) || projectMarkerExtensions.contains((lower as NSString).pathExtension)
        }
    }

    private func personalFiles(minSize: Int64, category: CleanCategory, result: inout CategoryResult,
                               counter: ScanCounter, isCancelled: () -> Bool,
                               skipProjects: Bool = false) -> [PersonalFile] {
        var files: [PersonalFile] = []
        let keys = Set(Self.personalKeys)
        for root in category.roots {
            let rootURL = home.appendingPathComponent(root.relativePath, isDirectory: true)
            guard FileManager.default.fileExists(atPath: rootURL.path) else { continue }
            if (try? FileManager.default.contentsOfDirectory(atPath: rootURL.path)) == nil {
                result.accessDenied = true
                continue
            }
            guard let enumerator = FileManager.default.enumerator(
                at: rootURL, includingPropertiesForKeys: Self.personalKeys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { continue }
            var seen = 0
            for case let url as URL in enumerator {
                seen += 1
                if seen % 500 == 0 {
                    counter.add(500)
                    if isCancelled() { return files }
                }
                guard let v = try? url.resourceValues(forKeys: keys) else { continue }
                if v.isPackage == true { continue }
                if v.isDirectory == true {
                    if Self.skippedFolderNames.contains(url.lastPathComponent.lowercased())
                        || (skipProjects && Self.isProjectFolder(url)) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard v.isRegularFile == true else { continue }
                // Never read files that live only in iCloud – that would download them.
                if v.isUbiquitousItem == true, v.ubiquitousItemDownloadingStatus != .current { continue }
                let size = Int64(v.totalFileAllocatedSize ?? 0)
                let length = Int64(v.fileSize ?? 0)
                guard size >= minSize, length > 0 else { continue }
                if Self.partialDownloadExtensions.contains(url.pathExtension.lowercased()) { continue }
                files.append(PersonalFile(url: url, root: root.relativePath, size: size, length: length,
                                          modified: v.contentModificationDate, created: v.creationDate,
                                          fileID: v.fileResourceIdentifier.map { "\($0)" }))
            }
            counter.add(seen % 500)
        }
        return files
    }

    private func scanLargeFiles(_ category: CleanCategory, counter: ScanCounter,
                                isCancelled: () -> Bool) -> CategoryResult {
        var result = CategoryResult(category: category.id)
        let relative = Self.relativeFormatter()
        for file in personalFiles(minSize: options.largeFileBytes, category: category, result: &result,
                                  counter: counter, isCancelled: isCancelled) {
            if case .denied(let why) = safety.validate(file.url, for: category.id) {
                result.skipped.append(SkippedItem(url: file.url, size: file.size, reason: why))
                continue
            }
            let folder = (file.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            let changed = file.modified.map { " · changed " + relative.localizedString(for: $0, relativeTo: now) } ?? ""
            result.items.append(CleanItem(url: file.url, category: category.id, rootPath: file.root, size: file.size,
                                          lastModified: file.modified, note: folder + changed, preselect: false))
        }
        result.items.sort { $0.size > $1.size }
        return result
    }

    private func scanDuplicates(_ category: CleanCategory, counter: ScanCounter,
                                isCancelled: @escaping () -> Bool) -> CategoryResult {
        var result = CategoryResult(category: category.id)
        let files = personalFiles(minSize: options.duplicateMinBytes, category: category, result: &result,
                                  counter: counter, isCancelled: isCancelled, skipProjects: true)

        // Same length is required; hard links to the same file are not duplicates.
        var bySize: [Int64: [PersonalFile]] = [:]
        for file in files { bySize[file.length, default: []].append(file) }
        var groups: [[PersonalFile]] = bySize.values.compactMap { group in
            var seenIDs = Set<String>()
            let unique = group.filter { file in file.fileID.map { seenIDs.insert($0).inserted } ?? true }
            return unique.count > 1 ? unique : nil
        }
        groups.sort { $0[0].length > $1[0].length }

        // Hash candidates in parallel: a quick sample first, then the full content.
        var confirmed = [[[PersonalFile]]](repeating: [], count: groups.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: groups.count) { i in
            guard !isCancelled() else { return }
            var sets: [[PersonalFile]] = []
            let bySample = Dictionary(grouping: groups[i]) { Self.hash($0.url, sampleOnly: true) ?? UUID().uuidString }
            for sampleGroup in bySample.values where sampleGroup.count > 1 {
                let byFull = Dictionary(grouping: sampleGroup) { Self.hash($0.url, sampleOnly: false) ?? UUID().uuidString }
                sets.append(contentsOf: byFull.values.filter { $0.count > 1 })
            }
            counter.add(groups[i].count)
            lock.lock(); confirmed[i] = sets; lock.unlock()
        }

        for set in confirmed.flatMap({ $0 }) {
            // Keep the oldest copy (then the shortest path) – it is never listed.
            let sorted = set.sorted {
                let a = $0.created ?? $0.modified ?? .distantFuture, b = $1.created ?? $1.modified ?? .distantFuture
                return a != b ? a < b : $0.url.path.count < $1.url.path.count
            }
            let keep = sorted[0]
            for copy in sorted.dropFirst() {
                if case .denied(let why) = safety.validate(copy.url, for: category.id) {
                    result.skipped.append(SkippedItem(url: copy.url, size: copy.size, reason: why))
                    continue
                }
                let keptAt = (keep.url.path as NSString).abbreviatingWithTildeInPath
                result.items.append(CleanItem(url: copy.url, category: category.id, rootPath: copy.root, size: copy.size,
                                              lastModified: copy.modified, note: "Copy of \(keptAt) (kept)",
                                              preselect: false, keepPath: keep.url.path))
            }
        }
        result.items.sort { $0.size > $1.size }
        return result
    }

    /// SHA-256 of the whole file, or of its first and last 64 KB when `sampleOnly`.
    static func hash(_ url: URL, sampleOnly: Bool) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunk = 1 << 20
        if sampleOnly {
            let sample = 64 * 1024
            if let head = try? handle.read(upToCount: sample) { hasher.update(data: head) }
            if let end = try? handle.seekToEnd(), end > UInt64(sample * 2) {
                try? handle.seek(toOffset: end - UInt64(sample))
                if let tail = try? handle.read(upToCount: sample) { hasher.update(data: tail) }
            }
        } else {
            while true {
                let more: Bool = autoreleasepool {
                    guard let data = try? handle.read(upToCount: chunk), !data.isEmpty else { return false }
                    hasher.update(data: data)
                    return true
                }
                if !more { break }
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Helpers

    static let measureKeys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey,
                                                 .fileAllocatedSizeKey, .contentModificationDateKey]

    /// Allocated size on disk and newest modification date. Never follows symlinks.
    /// Directories listed in `skipping` (absolute paths) are not entered.
    public static func measure(_ url: URL, counter: ScanCounter? = nil,
                               skipping: Set<String> = []) -> (size: Int64, newest: Date?) {
        let keys = Set(measureKeys)
        guard let values = try? url.resourceValues(forKeys: keys) else { return (0, nil) }
        var newest = values.contentModificationDate
        if values.isSymbolicLink == true { return (0, newest) }
        if values.isDirectory != true {
            counter?.add(1)
            return (Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0), newest)
        }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: measureKeys,
                                                              options: [], errorHandler: { _, _ in true }) else {
            return (0, newest)
        }
        var total: Int64 = 0
        var seen = 0
        for case let file as URL in enumerator {
            seen += 1
            if seen % 500 == 0 { counter?.add(500) }
            guard let v = try? file.resourceValues(forKeys: keys) else { continue }
            if let date = v.contentModificationDate, date > (newest ?? .distantPast) { newest = date }
            if v.isDirectory == true {
                if !skipping.isEmpty, skipping.contains(file.path) { enumerator.skipDescendants() }
                continue
            }
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
        }
        counter?.add(seen % 500)
        return (total, newest)
    }

    static func relativeFormatter() -> RelativeDateTimeFormatter {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        f.locale = Locale(identifier: "en_US")
        return f
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoPermissionError { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain,
           underlying.code == Int(EPERM) || underlying.code == Int(EACCES) { return true }
        return false
    }
}

/// Knows which apps are installed, including apps LaunchServices has not registered yet.
public enum InstalledApps {
    /// Bundle identifiers (lowercased) of apps in the usual application folders.
    static func bundleIDs() -> Set<String> {
        let fm = FileManager.default
        var folders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                       "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        // Apps inside vendor folders, e.g. /Applications/Adobe Photoshop 2025/Adobe Photoshop 2025.app
        for name in (try? fm.contentsOfDirectory(atPath: "/Applications")) ?? [] where !name.hasSuffix(".app") {
            folders.append("/Applications/" + name)
        }
        var ids = Set<String>()
        for folder in folders {
            for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".app") {
                if let id = Bundle(path: folder + "/" + name)?.bundleIdentifier { ids.insert(id.lowercased()) }
            }
        }
        return ids.union(pluginBundleIDs()).union(registeredExtensionIDs())
    }

    /// App groups declared in the code signatures of installed apps and their embedded extensions and helpers.
    public static func declaredAppGroups() -> Set<String> {
        let fm = FileManager.default
        var folders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                       "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        for name in (try? fm.contentsOfDirectory(atPath: "/Applications")) ?? [] where !name.hasSuffix(".app") {
            folders.append("/Applications/" + name)
        }
        var bundles: [String] = []
        for folder in folders {
            for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".app") {
                let app = folder + "/" + name
                bundles.append(app)
                for sub in ["Contents/PlugIns", "Contents/Library/LoginItems", "Contents/XPCServices",
                            "Contents/Library/LaunchServices", "Contents/Extensions"] {
                    for item in (try? fm.contentsOfDirectory(atPath: app + "/" + sub)) ?? [] where !item.hasPrefix(".") {
                        bundles.append(app + "/" + sub + "/" + item)
                    }
                }
            }
        }
        var groups = Set<String>()
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: bundles.count) { i in
            let found = appGroups(ofBundleAt: bundles[i])
            guard !found.isEmpty else { return }
            lock.lock(); groups.formUnion(found); lock.unlock()
        }
        return groups
    }

    static func appGroups(ofBundleAt path: String) -> Set<String> {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
              let code else { return [] }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else { return [] }
        return Set(groups.map { $0.lowercased() })
    }

    /// Every app extension macOS has registered, wherever its host app lives ("com.foo.Widget(1.0)").
    static func registeredExtensionIDs() -> Set<String> {
        Set(Shell.lines("/usr/bin/pluginkit", ["-m", "-A"]).compactMap { line in
            let id = line.split(separator: "(").first.map(String.init)?.trimmingCharacters(in: .whitespaces)
            return id?.isEmpty == false ? id!.lowercased() : nil
        })
    }

    /// Plug-ins installed without an app (Final Cut effects, audio units, Quick Look and Spotlight plug-ins, …).
    /// Their helpers have containers too, so they count as installed software.
    static let pluginFolders = [
        "Library/Plug-Ins/FxPlug", "Library/Audio/Plug-Ins/Components", "Library/Audio/Plug-Ins/VST3",
        "Library/Audio/Plug-Ins/VST", "Library/Audio/Plug-Ins/HAL", "Library/QuickLook", "Library/Spotlight",
        "Library/Internet Plug-Ins", "Library/PreferencePanes", "Library/Screen Savers", "Library/Input Methods",
        "Library/Services", "Library/Application Support/Final Cut Pro/Plug-Ins",
    ]

    static func pluginBundleIDs() -> Set<String> {
        let fm = FileManager.default
        var ids = Set<String>()
        for base in ["", NSHomeDirectory() + "/"] {
            for folder in pluginFolders {
                let path = (base.isEmpty ? "/" : base) + folder
                for name in (try? fm.contentsOfDirectory(atPath: path)) ?? [] where !name.hasPrefix(".") {
                    if let id = Bundle(path: path + "/" + name)?.bundleIdentifier { ids.insert(id.lowercased()) }
                }
            }
        }
        return ids
    }

    /// Asks Spotlight whether any bundle with this ID exists anywhere (other folders, external drives).
    /// If Spotlight cannot answer, the ID counts as found – never guess "not installed".
    public static func spotlightFinds(_ id: String) -> Bool {
        guard id.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else { return true }
        guard let out = Shell.execute("/usr/bin/mdfind", ["kMDItemCFBundleIdentifier == '\(id)'c"], timeout: 5),
              out.succeeded else { return true }
        return !out.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Lowercased letters and digits only: "INAV Configurator" == "inav-configurator".
    static func normalize(_ name: String) -> String {
        String(name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    /// Names of installed and running apps (CFBundleName, display name, file name, executable), normalized.
    static func appNames() -> Set<String> {
        var names = Set<String>()
        let fm = FileManager.default
        var folders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                       "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        for name in (try? fm.contentsOfDirectory(atPath: "/Applications")) ?? [] where !name.hasSuffix(".app") {
            folders.append("/Applications/" + name)
        }
        for folder in folders {
            for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".app") {
                guard let bundle = Bundle(path: folder + "/" + name) else { continue }
                let info = bundle.infoDictionary ?? [:]
                for n in [info["CFBundleName"] as? String, info["CFBundleDisplayName"] as? String,
                          info["CFBundleExecutable"] as? String, String(name.dropLast(4))].compactMap({ $0 }) {
                    names.insert(normalize(n))
                }
            }
        }
        for app in NSWorkspace.shared.runningApplications {
            if let n = app.localizedName { names.insert(normalize(n)) }
        }
        return names.filter { !$0.isEmpty }
    }

    /// A folder name counts as belonging to an installed app if it equals an app's name, or one is a prefix of
    /// the other ("Docker Desktop" ↔ "Docker"). Errs on the side of "installed".
    public static func nameMatcher(installed: Set<String>? = nil) -> @Sendable (String) -> Bool {
        let names = (installed ?? appNames()).map(normalize).filter { !$0.isEmpty }
        return { folder in
            let n = normalize(folder)
            guard !n.isEmpty else { return true }
            return names.contains { $0 == n || ($0.count >= 4 && n.count >= 4 && ($0.hasPrefix(n) || n.hasPrefix($0))) }
        }
    }

    static func vendor(_ bundleID: String) -> String? {
        let parts = bundleID.lowercased().split(separator: ".")
        return parts.count >= 3 ? parts[0] + "." + parts[1] : nil
    }

    /// An entry counts as installed if macOS or Spotlight knows the app, it is in an application or plug-in
    /// folder, or any installed app comes from the same vendor (helpers like com.google.Keystone belong to Chrome).
    public static func matcher(installed: Set<String>? = nil,
                               launchServices: @escaping @Sendable (String) -> Bool = {
                                   NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
                                       || spotlightFinds($0)
                               }) -> @Sendable (String) -> Bool {
        let ids = Set((installed ?? bundleIDs()).map { $0.lowercased() })
        let vendors = Set(ids.compactMap(vendor))
        return { id in
            let lower = id.lowercased()
            if ids.contains(lower) { return true }
            if let v = vendor(lower), vendors.contains(v) { return true }
            return launchServices(id)
        }
    }
}
