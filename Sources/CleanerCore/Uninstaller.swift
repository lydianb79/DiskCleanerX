import AppKit

/// An installed app the user can uninstall.
public struct InstalledApp: Sendable, Identifiable, Hashable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let bundleID: String
    public let version: String?
    /// Names the app may use for its folders (CFBundleName, display name, file name, executable).
    public let folderNames: [String]
}

/// Finds an app and everything it created in the user's Library, for review before moving it all to the Trash.
public enum Uninstaller {
    /// Library folders searched for an app's files (relative to home).
    public static let libraryFolders = [
        "Library/Application Support", "Library/Caches", "Library/Logs", "Library/Preferences",
        "Library/Preferences/ByHost", "Library/Saved Application State", "Library/HTTPStorages", "Library/WebKit",
        "Library/Containers",
    ]

    /// Marks the app bundle itself among the items (it lives outside the home folder).
    public static let appBundleRoot = "@app"

    /// Folder names too generic to attribute to a single app.
    static let genericNames: Set<String> = [
        "google", "microsoft", "adobe", "apple", "code", "data", "cache", "caches", "logs", "app", "application",
        "helper", "update", "updater", "electron", "java", "python", "node", "unity", "steam", "default",
    ]

    /// Apps in /Applications (and one vendor folder below) and ~/Applications, excluding Apple apps and DiskCleanerX.
    public static func installedApps(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [InstalledApp] {
        let fm = FileManager.default
        var folders = ["/Applications", home.path + "/Applications"]
        for base in folders {
            for name in (try? fm.contentsOfDirectory(atPath: base)) ?? [] where !name.hasSuffix(".app") && !name.hasPrefix(".") {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: base + "/" + name, isDirectory: &isDir), isDir.boolValue {
                    folders.append(base + "/" + name)
                }
            }
        }
        var apps: [InstalledApp] = []
        for folder in folders {
            for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".app") {
                let url = URL(fileURLWithPath: folder).appendingPathComponent(name)
                guard let app = describe(url), !app.bundleID.lowercased().hasPrefix("com.apple."),
                      app.bundleID != Bundle.main.bundleIdentifier, app.bundleID != "com.diskcleanerx.app" else { continue }
                apps.append(app)
            }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func describe(_ url: URL) -> InstalledApp? {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        let info = bundle.infoDictionary ?? [:]
        let fileName = url.deletingPathExtension().lastPathComponent
        // The name Finder shows (VS Code's internal name is just "Code").
        let display = fileName
        let names = [info["CFBundleName"] as? String, info["CFBundleDisplayName"] as? String, fileName,
                     info["CFBundleExecutable"] as? String].compactMap { $0 }
        return InstalledApp(url: url, name: display, bundleID: id,
                            version: info["CFBundleShortVersionString"] as? String,
                            folderNames: Array(Set(names)))
    }

    /// The app bundle plus every matching file in the user's Library and known data folders.
    /// Names shared with another installed app are never used for matching.
    public static func relatedItems(for app: InstalledApp, otherApps: [InstalledApp],
                                    home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                    safety: SafetyGuard, counter: ScanCounter = ScanCounter()) -> [CleanItem] {
        let fm = FileManager.default
        let id = app.bundleID.lowercased()
        let otherNames = Set(otherApps.filter { $0.id != app.id }.flatMap(\.folderNames).map { $0.lowercased() })
        let names = Set(app.folderNames.map { $0.lowercased() }.filter {
            $0.count >= 3 && !genericNames.contains($0) && !otherNames.contains($0)
        })

        var found: [(url: URL, root: String)] = [(app.url, appBundleRoot)]
        for folder in libraryFolders {
            let dir = home.appendingPathComponent(folder)
            for entry in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] {
                let lower = entry.lowercased()
                let matchesID = lower == id || lower.hasPrefix(id + ".")      // com.x.app, com.x.app.plist, …savedState
                let matchesName = names.contains(lower) && folder != "Library/Preferences"
                    && folder != "Library/Preferences/ByHost" && folder != "Library/Containers"
                if matchesID || matchesName { found.append((dir.appendingPathComponent(entry), folder)) }
            }
        }
        for known in KnownDataFolders.folders(forBundleID: app.bundleID, name: app.name)
        where fm.fileExists(atPath: home.appendingPathComponent(known.path).path) {
            found.append((home.appendingPathComponent(known.path), ""))
        }

        var items: [CleanItem] = []
        var seen = Set<String>()
        for (url, root) in found where seen.insert(url.path).inserted {
            let isApp = root == appBundleRoot
            let verdict = isApp ? safety.validateAppBundle(url) : safety.validate(url, for: .uninstall)
            guard verdict.isAllowed else { continue }
            let size = DiskScanner.measure(url, counter: counter).size
            let (note, preselect) = describeItem(root: root, isApp: isApp)
            items.append(CleanItem(url: url, category: .uninstall, rootPath: root, size: size, lastModified: nil,
                                   note: note, preselect: preselect, ownerBundleID: app.bundleID))
        }
        return items
    }

    static func describeItem(root: String, isApp: Bool) -> (String, Bool) {
        if isApp { return ("The app itself", true) }
        switch root {
        case "Library/Caches": return ("Cache", true)
        case "Library/Logs": return ("Logs", true)
        case "Library/Saved Application State": return ("Saved window state", true)
        case "Library/HTTPStorages", "Library/WebKit": return ("Web storage and cookies", true)
        case "Library/Preferences", "Library/Preferences/ByHost": return ("Settings", true)
        case "Library/Application Support": return ("App data – may contain your documents, downloads or settings", false)
        case "Library/Containers": return ("Sandbox container – may contain your documents and settings", false)
        default: return ("Data folder – may contain downloads such as AI models", false)
        }
    }
}
