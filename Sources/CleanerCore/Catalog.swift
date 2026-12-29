import Foundation

/// Every kind of item DiskCleanerX knows how to clean.
/// Nothing outside the roots listed in `Catalog` can ever be removed (enforced by `SafetyGuard`).
public enum CategoryID: String, CaseIterable, Sendable, Identifiable, Codable, Hashable {
    case userCaches
    case webCaches
    case userLogs
    case leftovers
    case xcodeDerivedData
    case simulatorCaches
    case xcodeDeviceSupport
    case devPackageCaches
    case toolCleanups
    case trash
    case installers
    case installerImages
    case oldDownloads
    case largeFiles
    case duplicates
    case hiddenData
    /// Files of one app being uninstalled (not part of a normal scan).
    case uninstall

    public var id: String { rawValue }
}

public enum CategoryKind: Sendable {
    /// Regenerable data (caches, logs, build products) – direct children of each root.
    case standard
    /// Items already in the user's Trash.
    case trash
    /// .dmg / .pkg files in ~/Downloads.
    case installers
    /// Items in ~/Downloads that have not changed for a long time.
    case oldDownloads
    /// Data left behind by apps that are no longer installed.
    case leftovers
    /// Cleanups performed by a developer tool's own command (brew cleanup, …).
    case tools
    /// Big personal files (searched recursively).
    case largeFiles
    /// Identical copies of personal files (searched recursively).
    case duplicates
    /// Known big data folders of apps and developer tools (e.g. ~/.lmstudio), measured as a whole.
    case hiddenData
    /// Everything belonging to one app the user chose to uninstall.
    case uninstall
    /// Browser-engine caches (Cache, Code Cache, GPUCache …) inside apps' Application Support folders.
    case webCaches
}

/// A directory (relative to the home folder) whose children are cleanup candidates.
public struct ScanRoot: Sendable, Hashable {
    public let relativePath: String
    /// Skip the whole root while one of these executables is running (matched by executable name).
    public let blockingProcesses: [String]
    /// Skip the whole root while a process whose command line contains one of these strings is running.
    public let blockingArguments: [String]
    /// Skip the whole root while an app with one of these bundle identifiers is running.
    public let blockingBundleIDs: [String]
    /// Skip individual entries that belong to a currently running app (e.g. ~/Library/Caches/com.google.Chrome).
    public let checkOwningApp: Bool
    /// Entries modified recently are listed but not pre-selected.
    public let applyRecentRule: Bool
    /// Found items may be pre-selected (only meaningful when the category pre-selects).
    public let preselect: Bool

    public init(_ relativePath: String,
                blockingProcesses: [String] = [],
                blockingArguments: [String] = [],
                blockingBundleIDs: [String] = [],
                checkOwningApp: Bool = false,
                applyRecentRule: Bool = false,
                preselect: Bool = true) {
        self.relativePath = relativePath
        self.blockingProcesses = blockingProcesses
        self.blockingArguments = blockingArguments
        self.blockingBundleIDs = blockingBundleIDs
        self.checkOwningApp = checkOwningApp
        self.applyRecentRule = applyRecentRule
        self.preselect = preselect
    }
}

public struct CleanCategory: Sendable, Identifiable, Hashable {
    public let id: CategoryID
    public let kind: CategoryKind
    public let title: String
    public let summary: String
    public let safetyNote: String
    public let symbol: String
    public let roots: [ScanRoot]
    /// Whether found items are selected automatically after a scan.
    public let preselect: Bool
    /// Items are always deleted permanently (moving Trash items to the Trash makes no sense).
    public let alwaysPermanent: Bool
    /// Personal files: always moved to the Trash (never deleted directly) and never pre-selected.
    public let personal: Bool
    /// Specific whole folders (relative to home) this category may remove – in addition to children of `roots`.
    public let exactItems: [String]

    init(id: CategoryID, kind: CategoryKind, title: String, summary: String, safetyNote: String, symbol: String,
         roots: [ScanRoot], preselect: Bool, alwaysPermanent: Bool = false, personal: Bool = false,
         exactItems: [String] = []) {
        self.exactItems = exactItems
        self.id = id
        self.kind = kind
        self.title = title
        self.summary = summary
        self.safetyNote = safetyNote
        self.symbol = symbol
        self.roots = roots
        self.preselect = preselect && !personal
        self.alwaysPermanent = alwaysPermanent
        self.personal = personal
    }

    /// Folders macOS guards with a privacy prompt; scanning them may wait for the user to click "Allow".
    public var touchesPrivacyProtectedFolders: Bool {
        roots.contains { ["Downloads", "Desktop", "Documents", "Movies", "Music", "Pictures", ".Trash"].contains($0.relativePath) }
    }

    public static func == (lhs: CleanCategory, rhs: CleanCategory) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public enum Catalog {
    static let xcodeProcesses = ["xcodebuild", "swift-build", "swift-frontend", "ibtool", "actool"]
    static let xcodeBundleIDs = ["com.apple.dt.Xcode"]
    /// Folders searched for large and duplicate personal files.
    public static let personalFolders = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"]

    public static let all: [CleanCategory] = [
        CleanCategory(
            id: .userCaches, kind: .standard,
            title: "App Caches",
            summary: "Temporary files apps keep so they can load things faster. Apps rebuild them automatically whenever they need them again.",
            safetyNote: "Caches of apps that are running and Apple system caches (iCloud, CloudKit, keychain helpers and other com.apple.* services) are never touched. Caches used in the last 24 hours are listed but not selected automatically.",
            symbol: "archivebox",
            roots: [ScanRoot("Library/Caches", checkOwningApp: true, applyRecentRule: true)],
            preselect: true),

        CleanCategory(
            id: .webCaches, kind: .webCaches,
            title: "App Web Caches",
            summary: "Caches that apps built on web technology (Claude, Slack, Discord, VS Code, Teams …) keep inside Application Support instead of the Caches folder. They are rebuilt automatically.",
            safetyNote: "Only well-known cache folders (Cache, Code Cache, GPUCache …) inside the data folder of web-based apps. Settings, logins and documents are never touched, and nothing is removed from an app while it is running.",
            symbol: "globe",
            roots: [ScanRoot("Library/Application Support", checkOwningApp: true)],
            preselect: true),

        CleanCategory(
            id: .userLogs, kind: .standard,
            title: "Log Files",
            summary: "Diagnostic logs and crash reports written by apps. They are only useful for troubleshooting.",
            safetyNote: "Logs of an app that is running are left alone until you quit it. System logs in /Library and /var are never touched.",
            symbol: "doc.text",
            roots: [ScanRoot("Library/Logs", checkOwningApp: true)],
            preselect: true),

        CleanCategory(
            id: .leftovers, kind: .leftovers,
            title: "App Leftovers",
            summary: "Saved window state, web storage, support files, web data, sandbox and group containers and login items of apps that are no longer installed on this Mac.",
            safetyNote: "Only lists folders of apps that macOS cannot find anywhere – no app, plug-in or extension. A login item only counts when the program it starts is gone, and a group container only when no installed app declares that group. Support folders, containers and login items are never selected automatically, and containers always go to the Trash. Items in /Library are only shown – removing them needs an administrator.",
            symbol: "puzzlepiece.extension",
            roots: [
                ScanRoot("Library/Saved Application State", checkOwningApp: true),
                ScanRoot("Library/HTTPStorages", checkOwningApp: true),
                ScanRoot("Library/WebKit", checkOwningApp: true),
                ScanRoot("Library/Application Support", checkOwningApp: true, preselect: false),
                ScanRoot(Catalog.containersRoot, checkOwningApp: true, preselect: false),
                ScanRoot(Catalog.groupContainersRoot, checkOwningApp: true, preselect: false),
                ScanRoot(LaunchItems.userRoot, checkOwningApp: true, preselect: false),
            ],
            preselect: true),

        CleanCategory(
            id: .xcodeDerivedData, kind: .standard,
            title: "Xcode Derived Data",
            summary: "Intermediate build products and indexes. Xcode regenerates them on the next build.",
            safetyNote: "Never touched while Xcode is open or a build is running – a build in progress could break. Your projects and Archives are always left alone.",
            symbol: "hammer",
            roots: [ScanRoot("Library/Developer/Xcode/DerivedData",
                             blockingProcesses: xcodeProcesses, blockingBundleIDs: xcodeBundleIDs,
                             applyRecentRule: true)],
            preselect: true),

        CleanCategory(
            id: .simulatorCaches, kind: .standard,
            title: "Simulator Caches",
            summary: "Runtime caches of the iOS / watchOS / visionOS Simulator. They are rebuilt automatically.",
            safetyNote: "Never touched while the Simulator is running. Your simulator devices and the data inside them are always kept.",
            symbol: "iphone",
            roots: [ScanRoot("Library/Developer/CoreSimulator/Caches",
                             blockingProcesses: ["simctl", "launchd_sim", "xcodebuild"],
                             blockingBundleIDs: ["com.apple.iphonesimulator", "com.apple.dt.Xcode"],
                             applyRecentRule: true)],
            preselect: true),

        CleanCategory(
            id: .xcodeDeviceSupport, kind: .standard,
            title: "Device Support Files",
            summary: "Debug symbols Xcode copied from iPhones, iPads and Watches you connected. Xcode copies them again the next time you connect that device.",
            safetyNote: "Never selected automatically: when you next connect that device, Xcode spends a few minutes copying these files again.",
            symbol: "cable.connector",
            roots: ["iOS DeviceSupport", "watchOS DeviceSupport", "tvOS DeviceSupport", "visionOS DeviceSupport"].map {
                ScanRoot("Library/Developer/Xcode/\($0)", blockingProcesses: xcodeProcesses, blockingBundleIDs: xcodeBundleIDs)
            },
            preselect: false),

        CleanCategory(
            id: .devPackageCaches, kind: .standard,
            title: "Developer Package Caches",
            summary: "Download caches of npm, Gradle, Cargo and pip. Packages are downloaded again when a project needs them.",
            safetyNote: "Each cache is left alone while its tool is running. Installed packages and your projects are never touched. (Homebrew, CocoaPods, SwiftPM and Yarn caches are under App Caches.)",
            symbol: "shippingbox",
            roots: [
                ScanRoot(".npm/_cacache", blockingProcesses: ["npm", "node", "npx", "yarn", "pnpm"]),
                ScanRoot(".gradle/caches", blockingArguments: ["GradleDaemon", "GradleWrapperMain", "gradle-launcher"]),
                ScanRoot(".cargo/registry/cache", blockingProcesses: ["cargo", "rustc", "rustup"]),
                ScanRoot(".cache/pip", blockingProcesses: ["pip", "pip3"]),
            ],
            preselect: true),

        CleanCategory(
            id: .toolCleanups, kind: .tools,
            title: "Developer Tool Cleanups",
            summary: "Lets Homebrew, Docker, Xcode and Go clean up after themselves using their own official cleanup commands.",
            safetyNote: "DiskCleanerX never deletes these files itself – it runs the tool's own command (for example “brew cleanup”). Docker only removes build cache and images no container uses – never containers or volumes (your databases).",
            symbol: "wrench.and.screwdriver",
            roots: [],
            preselect: true),

        CleanCategory(
            id: .trash, kind: .trash,
            title: "Trash",
            summary: "Files you already moved to the Trash.",
            safetyNote: "Emptying the Trash is permanent, so it is never selected automatically.",
            symbol: "trash",
            roots: [ScanRoot(".Trash")],
            preselect: false, alwaysPermanent: true),

        CleanCategory(
            id: .installers, kind: .installers,
            title: "Installer Files",
            summary: "Disk images (.dmg, .xip) and installer packages (.pkg) in your Downloads folder, usually not needed once the app is installed.",
            safetyNote: "Never selected automatically – review them first. Disk images that are mounted and downloads that are still in progress are left alone.",
            symbol: "square.and.arrow.down",
            roots: [ScanRoot("Downloads")],
            preselect: false),

        CleanCategory(
            id: .installerImages, kind: .standard,
            title: "VM & OS Installer Images",
            summary: "Operating system images apps downloaded for installing: Windows ISOs fetched by Parallels Desktop and iPhone/iPad software updates downloaded by Finder.",
            safetyNote: "Only needed to install a system again – the app downloads them again when needed. Never selected automatically, and left alone while Parallels is running (a download may be in progress). Your virtual machines are never touched.",
            symbol: "opticaldisc",
            roots: [
                ScanRoot("Library/Parallels/Downloads", blockingBundleIDs: ["com.parallels.desktop.console"]),
                ScanRoot("Library/iTunes/iPhone Software Updates"),
                ScanRoot("Library/iTunes/iPad Software Updates"),
                ScanRoot("Library/iTunes/iPod Software Updates"),
            ],
            preselect: false),

        CleanCategory(
            id: .oldDownloads, kind: .oldDownloads,
            title: "Old Downloads",
            summary: "Items in your Downloads folder that have not changed for a long time.",
            safetyNote: "These may be personal files: nothing is selected automatically, and everything goes to the Trash – never deleted directly.",
            symbol: "clock.arrow.circlepath",
            roots: [ScanRoot("Downloads")],
            preselect: false, personal: true),

        CleanCategory(
            id: .largeFiles, kind: .largeFiles,
            title: "Large Files",
            summary: "The biggest files in Desktop, Documents, Downloads, Movies, Music and Pictures.",
            safetyNote: "Personal files: nothing is selected automatically, and everything goes to the Trash. Photos, Music and Final Cut libraries and app bundles are never looked into.",
            symbol: "doc.zipper",
            roots: personalFolders.map { ScanRoot($0) },
            preselect: false, personal: true),

        CleanCategory(
            id: .duplicates, kind: .duplicates,
            title: "Duplicate Files",
            summary: "Byte-for-byte identical copies of the same file in Desktop, Documents and Downloads.",
            safetyNote: "The oldest copy is always kept and never listed. Copies are compared by content (SHA-256). Software projects, app-managed media folders (Movies, Music, Pictures) and build folders are never searched – duplicates there are intentional.",
            symbol: "doc.on.doc",
            roots: ["Desktop", "Documents", "Downloads"].map { ScanRoot($0) },
            preselect: false, personal: true),

        CleanCategory(
            id: .hiddenData, kind: .hiddenData,
            title: "Hidden App & AI Data",
            summary: "Big hidden folders of apps and developer tools in your home folder – AI models (LM Studio, Ollama, Hugging Face), SDKs, toolchains and extensions.",
            safetyNote: "Only a fixed list of known folders is measured, and each shows whether its app or tool is still installed. Nothing is selected automatically, and everything goes to the Trash – these folders can hold models or environments you still want.",
            symbol: "eye.slash",
            roots: [],
            preselect: false, personal: true,
            exactItems: KnownDataFolders.all.map(\.path)),
    ]

    /// Categories that are not part of a normal scan.
    public static let special: [CleanCategory] = [

        CleanCategory(
            id: .uninstall, kind: .uninstall,
            title: "Uninstall",
            summary: "An app and the files it created in your Library.",
            safetyNote: "Only lists files that carry the app's exact identifier or name. An app can't be uninstalled while it is running, Apple apps can't be removed at all, and everything goes to the Trash.",
            symbol: "xmark.app",
            roots: Uninstaller.libraryFolders.map { ScanRoot($0) },
            preselect: false, personal: true,
            exactItems: KnownDataFolders.all.map(\.path)),
    ]

    static var every: [CleanCategory] { all + special }


    public static func category(_ id: CategoryID) -> CleanCategory {
        every.first { $0.id == id }!
    }

    /// All directories DiskCleanerX is allowed to remove children from.
    /// Sandbox containers: one folder per sandboxed app or extension, named after its bundle ID.
    public static let containersRoot = "Library/Containers"
    /// Data an app shares with its extensions or sibling apps, named after an app group ("TEAMID.com.foo", "group.com.foo").
    public static let groupContainersRoot = "Library/Group Containers"

    public static var allRootPaths: [String] {
        Array(Set(every.flatMap { $0.roots.map(\.relativePath) })).sorted()
    }

    /// All whole folders (relative to home) some category may remove.
    public static var allExactItems: [String] {
        Array(Set(every.flatMap(\.exactItems))).sorted()
    }

    public static func root(_ relativePath: String, in category: CategoryID) -> ScanRoot? {
        self.category(category).roots.first { $0.relativePath == relativePath }
    }
}
