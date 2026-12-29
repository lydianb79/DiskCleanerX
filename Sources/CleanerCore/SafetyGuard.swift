import Foundation

public enum SafetyVerdict: Equatable, Sendable {
    case allowed
    case denied(String)

    public var isAllowed: Bool { self == .allowed }
}

/// The last line of defence: every path is checked here both when it is scanned **and again
/// immediately before it is removed**. A path is only allowed when *all* of these hold:
///
/// * it is a child (never the root itself) of one of the approved cleanup roots,
/// * every approved root lies inside the user's home folder,
/// * after resolving symlinks in its parent directories it is still inside that root
///   (so a symlink like `~/Library/Caches/x -> ~/Documents` can never redirect a deletion),
/// * it is not a mount point / different volume,
/// * no component of it is on the protected list (iCloud, CloudKit, keychains, iOS backups, …),
/// * it is not an Apple system folder below ~/Library, except for a few known-safe caches,
/// * it is not inside a library package (Photos, Music, Final Cut, …) or an app bundle,
/// * it is not one of the user's exclusions, inside one, or a folder that contains one.
///
/// The final path component is deliberately *not* resolved: if it is a symlink,
/// only the link itself is removed, never its target.
public struct SafetyGuard: Sendable {
    public let homePath: String
    /// Every approved root, resolved: relative path → absolute path.
    private let roots: [String: String]
    public var rootPaths: [String] { Array(roots.values) }
    public let exclusions: [String]
    private let libraryPath: String

    /// Never removed, wherever they appear below a root (compared case-insensitively).
    public static let protectedNames: Set<String> = [
        "cloudkit",
        "com.apple.bird",                 // iCloud Drive
        "com.apple.cloudd",
        "com.apple.icloudhelper",
        "com.apple.nsurlsessiond",        // in-flight background downloads
        "com.apple.akd",                  // Apple ID authentication
        "com.apple.containermanagerd",
        "com.apple.homed",
        "com.apple.passd",                // Wallet
        "com.apple.screentimeagent",
        "com.apple.sharedfilelist",
        "familycircle",
        "keychains",
        "mobilesync",                     // iPhone / iPad backups
        "addressbook",
        "callhistorydb",
        "callhistorytransactions",
        "knowledge",
        "mobile documents",               // iCloud Drive
        "cloudstorage",                   // Dropbox, OneDrive, Google Drive file providers
        "diskcleanerx",                   // our own logs and history
        "maccleaner",                     // … from before the app was renamed
    ]

    /// Apple folders below ~/Library that are known to be safe to remove.
    /// All other `com.apple.*` folders are left alone.
    public static let allowedAppleItems: Set<String> = [
        "com.apple.safari",
        "com.apple.dt.xcode",
        "com.apple.helpd",
        "com.apple.python",
    ]

    /// Packages that hold a whole library of personal data. Nothing inside them, and the packages
    /// themselves, is ever removed.
    public static let libraryPackageExtensions: Set<String> = [
        "photoslibrary", "photolibrary", "migratedphotolibrary", "aplibrary", "musiclibrary", "tvlibrary",
        "imovielibrary", "fcpbundle", "logicx", "band", "theater", "lrcat", "lrdata", "cocatalog",
    ]

    /// Belt and braces: even if a root were misconfigured, these are never touched.
    static let forbiddenPrefixes = ["/system", "/library", "/bin", "/sbin", "/usr", "/applications",
                                    "/opt", "/etc", "/cores", "/volumes", "/private/etc"]

    public init(home: URL, relativeRoots: [String] = Catalog.allRootPaths, exclusions: [String] = []) {
        let home = Self.canonical(home.path) ?? home.standardizedFileURL.path
        self.homePath = home
        self.libraryPath = home + "/Library"
        var roots: [String: String] = [:]
        for rel in relativeRoots {
            let parts = rel.split(separator: "/")
            guard !rel.isEmpty, !rel.hasPrefix("/"), !parts.contains(".."), !parts.contains(".") else { continue }
            // A root only exists for us if it is a real directory that resolves to a path inside home.
            guard let resolved = Self.canonical(home + "/" + rel), Self.isStrictlyInside(resolved, home) else { continue }
            roots[rel] = resolved
        }
        self.roots = roots
        self.exclusions = exclusions.map { Self.canonical($0) ?? URL(fileURLWithPath: $0).standardizedFileURL.path }
    }

    /// Roots of the regenerable (non-personal) categories – the default for `validate(_:)`.
    static let regenerableRoots: Set<String> = Set(Catalog.all.filter { !$0.personal }.flatMap { $0.roots.map(\.relativePath) })

    /// Checks `url` against the roots of `category` only: a cache item can never reach into Documents,
    /// even though "Large Files" may look there. Without a category, only regenerable locations are allowed.
    public func validate(_ url: URL, for category: CategoryID? = nil) -> SafetyVerdict {
        let allowedRelative = category.map { Set(Catalog.category($0).roots.map(\.relativePath)) } ?? Self.regenerableRoots
        let rootPaths = roots.filter { allowedRelative.contains($0.key) }.map(\.value)
        guard url.isFileURL else { return .denied("Not a local file") }
        let name = url.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", name != "/" else {
            return .denied("Invalid file name")
        }
        guard url.path.hasPrefix("/") else { return .denied("Relative paths are not allowed") }

        // Resolve every directory above the item, but not the item itself.
        guard let parent = Self.canonical(url.deletingLastPathComponent().path) else {
            return .denied("Location no longer exists")
        }
        let candidate = parent + "/" + name

        let lower = candidate.lowercased()
        if Self.forbiddenPrefixes.contains(where: { lower == $0 || lower.hasPrefix($0 + "/") }) {
            return .denied("System location")
        }
        guard Self.isStrictlyInside(candidate, homePath) else {
            return .denied("Outside your home folder")
        }
        // Either a child of one of the category's roots, or exactly one of its listed whole folders.
        let exactItems = category.map { Catalog.category($0).exactItems } ?? []
        let isExactItem = exactItems.contains { rel in
            let folder = (rel as NSString).deletingLastPathComponent
            guard let resolvedParent = Self.canonical(folder.isEmpty ? homePath : homePath + "/" + folder) else { return false }
            return (resolvedParent + "/" + (rel as NSString).lastPathComponent).lowercased() == lower
        }
        let root: String
        if let match = rootPaths.first(where: { Self.isStrictlyInside(candidate, $0) }) {
            root = match
        } else if isExactItem {
            root = homePath
        } else {
            return .denied("Not in an approved cleanup location")
        }
        if let excluded = exclusions.first(where: {
            lower == $0.lowercased() || Self.isStrictlyInside(candidate, $0) || Self.isStrictlyInside($0, candidate)
        }) {
            return .denied("Excluded in Settings (\((excluded as NSString).abbreviatingWithTildeInPath))")
        }

        let relative = String(candidate.dropFirst(root.count + 1))
        let components = relative.split(separator: "/").map { $0.lowercased() }
        // Web caches: only the known cache folders directly inside an app's data folder ("Claude/Code Cache").
        if category == .webCaches {
            let inside = components.dropFirst().joined(separator: "/")
            guard components.count >= 2,
                  DiskScanner.webCacheFolderNames.map({ $0.lowercased() }).contains(inside) else {
                return .denied("Not a web cache folder")
            }
        }
        if let hit = components.first(where: { Self.protectedNames.contains($0) }) {
            return .denied("Protected item (\(hit))")
        }
        if let hit = components.first(where: { Self.libraryPackageExtensions.contains(($0 as NSString).pathExtension) }) {
            return .denied("Part of a media library (\(hit))")
        }
        if components.dropLast().contains(where: { $0.hasSuffix(".app") }) {
            return .denied("Inside an app bundle")
        }
        if !isExactItem, Self.isStrictlyInside(root, libraryPath) || root.lowercased() == libraryPath.lowercased(),
           let first = components.first, first.hasPrefix("com.apple."),
           !Self.allowedAppleItems.contains(first.replacingOccurrences(of: ".savedstate", with: "")) {
            return .denied("Apple system data")
        }

        // The item must exist (checked without following a final symlink) and live on the same volume.
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: candidate) else {
            return .denied("Item no longer exists")
        }
        if let parentAttrs = try? fm.attributesOfItem(atPath: parent),
           let dev = attrs[.systemNumber] as? NSNumber,
           let parentDev = parentAttrs[.systemNumber] as? NSNumber,
           dev != parentDev {
            return .denied("Mount point or different volume")
        }
        return .allowed
    }

    /// Strict check for moving an app bundle to the Trash (uninstaller only):
    /// it must be a real `.app` directly in /Applications or ~/Applications (or one vendor folder below),
    /// must not be an Apple app or DiskCleanerX itself, and must not be excluded.
    public func validateAppBundle(_ url: URL) -> SafetyVerdict {
        guard url.isFileURL, url.pathExtension.lowercased() == "app" else { return .denied("Not an app") }
        guard let parent = Self.canonical(url.deletingLastPathComponent().path) else {
            return .denied("Location no longer exists")
        }
        let candidate = parent + "/" + url.lastPathComponent
        let appFolders = ["/applications", (homePath + "/Applications").lowercased()]
        let grandparent = (parent as NSString).deletingLastPathComponent.lowercased()
        let inAppFolder = appFolders.contains(parent.lowercased())
            || (appFolders.contains(grandparent) && !parent.lowercased().hasSuffix(".app"))
        guard inAppFolder else { return .denied("Only apps in Applications can be uninstalled") }

        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: candidate) else { return .denied("App no longer exists") }
        guard (attrs[.type] as? FileAttributeType) == .typeDirectory else { return .denied("Not an app bundle") }
        guard let bundleID = Bundle(path: candidate)?.bundleIdentifier else { return .denied("App has no identifier") }
        if bundleID.lowercased().hasPrefix("com.apple.") { return .denied("Apple apps cannot be removed") }
        if bundleID == Bundle.main.bundleIdentifier || bundleID == "com.diskcleanerx.app" {
            return .denied("DiskCleanerX cannot remove itself")
        }
        let lower = candidate.lowercased()
        if let excluded = exclusions.first(where: { lower == $0.lowercased() || Self.isStrictlyInside(candidate, $0) }) {
            return .denied("Excluded in Settings (\((excluded as NSString).abbreviatingWithTildeInPath))")
        }
        return .allowed
    }

    // MARK: Helpers

    static func isStrictlyInside(_ path: String, _ directory: String) -> Bool {
        let p = path.lowercased(), d = directory.lowercased()
        return p.count > d.count + 1 && p.hasPrefix(d + "/")
    }

    /// `realpath(3)`: resolves symlinks, `.` and `..`. Returns nil if the path does not exist.
    static func canonical(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
