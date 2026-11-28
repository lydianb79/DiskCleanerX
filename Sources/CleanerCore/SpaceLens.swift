import Foundation

/// Read-only disk usage explorer. It never modifies anything.
public enum SpaceLens {
    public struct Entry: Sendable, Identifiable, Hashable {
        public var id: String { url.path }
        public let url: URL
        public let size: Int64
        public let isFolder: Bool       // can be opened in Space Lens (directory, not a package)
        public let isPackage: Bool
        public let note: String?

        public var name: String { url.lastPathComponent }
    }

    /// Folders macOS only lets apps with Full Disk Access read. Without it they are skipped instead
    /// of triggering a privacy prompt for every app's data.
    public static func protectedFolders(home: URL) -> Set<String> {
        let lib = home.appendingPathComponent("Library").path
        return Set([
            "Containers", "Group Containers", "Mail", "Messages", "Safari", "Cookies", "HomeKit",
            "IdentityServices", "Suggestions", "Biome", "DuetExpertCenter", "Accounts", "Calendars", "Reminders",
            "Metadata/CoreSpotlight", "Application Support/AddressBook", "Application Support/CallHistoryDB",
            "Application Support/com.apple.TCC", "Application Support/MobileSync", "Application Support/Knowledge",
            "Daemon Containers", "Autosave Information", "Sharing", "Trial", "PersonalizationPortrait",
        ].map { lib + "/" + $0 } + [home.appendingPathComponent(".Trash").path])
    }

    /// Full Disk Access test: ~/Library/Safari exists for every user and is only readable with it.
    public static func hasFullDiskAccess(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("Library/Safari").path)) != nil
    }

    /// The direct children of a folder (fast, nothing measured yet). Nil if the folder cannot be read.
    public static func list(_ folder: URL) -> [URL]? {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]) else { return nil }
        return urls.filter { (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true }
    }

    /// Measures one item. Folders macOS reserves for Full Disk Access are skipped instead of prompting.
    public static func measure(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                               skipped: Set<String>, counter: ScanCounter = ScanCounter()) -> Entry {
        if skipped.contains(url.path) {
            return Entry(url: url, size: 0, isFolder: false, isPackage: false,
                         note: "Protected by macOS – grant Full Disk Access to measure")
        }
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        let size = DiskScanner.measure(url, counter: counter, skipping: skipped).size
        let isPackage = v?.isPackage == true
        return Entry(url: url, size: size, isFolder: v?.isDirectory == true && !isPackage, isPackage: isPackage, note: nil)
    }

    public static func skippedFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Set<String> {
        hasFullDiskAccess(home: home) ? [] : protectedFolders(home: home)
    }

    /// Folders that make macOS ask the user for permission the first time they are read.
    public static func asksPermission(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"]
            .map { home.appendingPathComponent($0).path }.contains(url.path)
    }

    /// The children of `folder` with their sizes, biggest first.
    public static func children(of folder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                counter: ScanCounter = ScanCounter()) -> (entries: [Entry], denied: Bool) {
        guard let urls = list(folder) else { return ([], true) }
        let skipped = skippedFolders(home: home)
        var entries = [Entry?](repeating: nil, count: urls.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: urls.count) { i in
            let entry = measure(urls[i], home: home, skipped: skipped, counter: counter)
            lock.lock(); entries[i] = entry; lock.unlock()
        }
        return (entries.compactMap { $0 }.sorted { $0.size > $1.size }, false)
    }
}
