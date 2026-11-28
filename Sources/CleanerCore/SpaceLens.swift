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

    // MARK: Treemap

    /// Squarified treemap: rectangles for `values` (largest first) that fill `rect`, with proportional areas
    /// and tiles as close to square as possible.
    public static func treemap(_ values: [Double], in rect: CGRect) -> [CGRect] {
        var result = [CGRect](repeating: .zero, count: values.count)
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return result }
        let scale = Double(rect.width * rect.height) / total
        let areas = values.map { max($0, 0) * scale }
        var remaining = rect
        var i = 0
        while i < areas.count {
            let short = Double(min(remaining.width, remaining.height))
            func worst(_ sum: Double, _ row: [Int]) -> Double {
                let s2 = sum * sum, w2 = short * short
                return row.map { areas[$0] > 0 ? max(w2 * areas[$0] / s2, s2 / (w2 * areas[$0])) : .infinity }.max() ?? .infinity
            }
            var row = [i], rowSum = areas[i], j = i + 1
            while j < areas.count, worst(rowSum + areas[j], row + [j]) <= worst(rowSum, row) {
                row.append(j); rowSum += areas[j]; j += 1
            }
            let thickness = short > 0 ? rowSum / short : 0
            let vertical = remaining.width >= remaining.height   // the row runs down the left edge
            var offset = 0.0
            for k in row {
                let length = thickness > 0 ? areas[k] / thickness : 0
                result[k] = vertical
                    ? CGRect(x: remaining.minX, y: remaining.minY + offset, width: thickness, height: length)
                    : CGRect(x: remaining.minX + offset, y: remaining.minY, width: length, height: thickness)
                offset += length
            }
            remaining = vertical
                ? CGRect(x: remaining.minX + thickness, y: remaining.minY,
                         width: max(remaining.width - thickness, 0), height: remaining.height)
                : CGRect(x: remaining.minX, y: remaining.minY + thickness,
                         width: remaining.width, height: max(remaining.height - thickness, 0))
            i = j
        }
        return result
    }

    /// The personal folder (Desktop, Documents, …) that contains `url`, if any – Space Lens may only
    /// move items inside these to the Trash.
    public static func personalRoot(of url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        Catalog.personalFolders.first { url.path.hasPrefix(home.appendingPathComponent($0).path + "/") }
    }
}
