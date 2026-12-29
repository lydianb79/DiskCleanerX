import Foundation

/// Where DiskCleanerX can help with an entry of the System Data breakdown.
public enum SystemDataLink: Sendable, Hashable {
    case category(CategoryID)
    case spaceLens(String)
    case uninstaller
    case fullDiskAccess
}

public struct SystemDataEntry: Sendable, Identifiable, Hashable {
    public let id: String
    public let title: String
    /// Nil when it cannot be measured (e.g. needs Full Disk Access).
    public let size: Int64?
    public let explanation: String
    public let advice: String
    public let link: SystemDataLink?
    public let symbol: String
}

/// Read-only breakdown of what macOS lumps into "System Data" in Storage settings.
public enum SystemDataReport {
    public static func measure(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                               disk: DiskInfo = .current(), counter: ScanCounter = ScanCounter()) -> [SystemDataEntry] {
        let fda = SpaceLens.hasFullDiskAccess(home: home)
        let skipped = SpaceLens.skippedFolders(home: home)
        let lib = home.appendingPathComponent("Library")
        func size(_ url: URL, skipping: Set<String> = []) -> Int64? {
            FileManager.default.fileExists(atPath: url.path)
                ? DiskScanner.measure(url, counter: counter, skipping: skipping).size : nil
        }

        // Every measurement is independent – run them in parallel.
        var jobs: [() -> SystemDataEntry?] = []

        jobs.append {
            SystemDataEntry(id: "purgeable", title: "Purgeable space", size: disk.purgeable,
                            explanation: "iCloud copies and Apple caches macOS keeps until the space is needed.",
                            advice: "Nothing to do – macOS frees it automatically, and it already counts as available.",
                            link: nil, symbol: "arrow.3.trianglepath")
        }
        jobs.append {
            let docker = lib.appendingPathComponent("Containers/com.docker.docker/Data/vms")
            guard let bytes = size(docker), bytes > 0 else { return nil }
            return SystemDataEntry(id: "docker", title: "Docker Desktop's virtual disk", size: bytes,
                                   explanation: "All Docker images, containers, volumes and build cache live in one file.",
                                   advice: "Clear the build cache and unused images – Docker then shrinks the file over time.",
                                   link: .category(.toolCleanups), symbol: "shippingbox")
        }
        jobs.append {
            // Virtual machines that apps download for their own use.
            let vmFolders = ["Application Support/Claude/vm_bundles"].map { lib.appendingPathComponent($0) }
            let bytes = vmFolders.compactMap { size($0) }.reduce(0, +)
            guard bytes > 0 else { return nil }
            return SystemDataEntry(id: "appvms", title: "Built-in virtual machines of apps", size: bytes,
                                   explanation: "Apps like Claude download a small Linux system to run code safely.",
                                   advice: "Keep it – the app needs it and would download it again.",
                                   link: nil, symbol: "cpu")
        }
        jobs.append {
            let pvm = [home.appendingPathComponent("Parallels"), lib.appendingPathComponent("Parallels")]
            let bytes = pvm.compactMap { size($0) }.reduce(0, +)
            guard bytes > 0 else { return nil }
            return SystemDataEntry(id: "parallels", title: "Parallels virtual machines and downloads", size: bytes,
                                   explanation: "Your virtual machines plus installer images Parallels downloaded.",
                                   advice: "Remove VMs you no longer use in Parallels. Downloaded installer images can go.",
                                   link: .category(.installerImages), symbol: "pc")
        }
        jobs.append {
            let fm = FileManager.default
            let hidden = ((try? fm.contentsOfDirectory(atPath: home.path)) ?? [])
                .filter { $0.hasPrefix(".") && $0 != ".Trash" && $0 != ".DS_Store" && $0 != ".localized" }
            let bytes = hidden.compactMap { size(home.appendingPathComponent($0)) }.reduce(0, +)
            guard bytes > 0 else { return nil }
            return SystemDataEntry(id: "hidden", title: "Hidden folders in your home folder", size: bytes,
                                   explanation: "Developer tools, AI models and app data in folders starting with a dot (.cache, .npm, .lmstudio …).",
                                   advice: "See which ones are known and safe to remove.",
                                   link: .category(.hiddenData), symbol: "eye.slash")
        }
        jobs.append {
            // Without the app VMs and backups listed separately, so nothing is counted twice.
            let separate: Set<String> = [lib.appendingPathComponent("Application Support/Claude/vm_bundles").path,
                                         lib.appendingPathComponent("Application Support/MobileSync").path]
            guard let bytes = size(lib.appendingPathComponent("Application Support"),
                                   skipping: skipped.union(separate)) else { return nil }
            return SystemDataEntry(id: "support", title: "App data (Application Support)", size: bytes,
                                   explanation: "Settings, databases, downloads and caches of your apps.",
                                   advice: "Remove apps you don't use with their data, or clear web caches.",
                                   link: .uninstaller, symbol: "folder.badge.gearshape")
        }
        jobs.append {
            guard let bytes = size(lib.appendingPathComponent("Caches"), skipping: skipped) else { return nil }
            return SystemDataEntry(id: "caches", title: "Caches", size: bytes,
                                   explanation: "Temporary files apps rebuild whenever needed.",
                                   advice: "Clear them safely with a scan.", link: .category(.userCaches), symbol: "archivebox")
        }
        jobs.append {
            guard let bytes = size(lib.appendingPathComponent("Developer")) else { return nil }
            return SystemDataEntry(id: "developer", title: "Xcode and Simulator data", size: bytes,
                                   explanation: "Build products, device support files and Simulator devices.",
                                   advice: "Clear Derived Data and caches; review Device Support files.",
                                   link: .category(.xcodeDerivedData), symbol: "hammer")
        }
        jobs.append {
            guard let bytes = size(lib.appendingPathComponent("Mobile Documents")) else { return nil }
            return SystemDataEntry(id: "icloud", title: "iCloud Drive files kept on this Mac", size: bytes,
                                   explanation: "Local copies of files stored in iCloud Drive.",
                                   advice: "In Finder, right-click files → Remove Download to keep them only in iCloud.",
                                   link: .spaceLens(lib.appendingPathComponent("Mobile Documents").path), symbol: "icloud")
        }
        jobs.append {
            guard let bytes = size(lib.appendingPathComponent("Logs")) else { return nil }
            return SystemDataEntry(id: "logs", title: "Logs", size: bytes,
                                   explanation: "Diagnostic logs and crash reports.",
                                   advice: "Clear them safely with a scan.", link: .category(.userLogs), symbol: "doc.text")
        }
        jobs.append {
            guard let bytes = size(URL(fileURLWithPath: "/private/var/vm")) else { return nil }
            return SystemDataEntry(id: "swap", title: "Memory swap and sleep image", size: bytes,
                                   explanation: "Used by macOS when memory is full and for sleeping.",
                                   advice: "Managed by macOS – it shrinks after a restart.", link: nil, symbol: "memorychip")
        }
        for (id, title, path, symbol, explanation) in [
            ("mail", "Mail", "Mail", "envelope", "Your mailboxes and attachments."),
            ("messages", "Messages", "Messages", "message", "Message history and attachments."),
            ("backups", "iPhone and iPad backups", "Application Support/MobileSync/Backup", "iphone",
             "Backups made with Finder."),
        ] {
            jobs.append {
                let url = lib.appendingPathComponent(path)
                if !fda {
                    return SystemDataEntry(id: id, title: title, size: nil, explanation: explanation,
                                           advice: "macOS only lets DiskCleanerX measure this with Full Disk Access.",
                                           link: .fullDiskAccess, symbol: symbol)
                }
                guard let bytes = size(url), bytes > 0 else { return nil }
                let advice = id == "backups" ? "Delete old backups in Finder → your device → Manage Backups."
                    : "Manage it in the \(title) app."
                return SystemDataEntry(id: id, title: title, size: bytes, explanation: explanation,
                                       advice: advice, link: nil, symbol: symbol)
            }
        }
        jobs.append {
            let snapshots = Shell.lines("/usr/bin/tmutil", ["listlocalsnapshots", "/"])
                .filter { $0.contains("com.apple.TimeMachine") }
            guard !snapshots.isEmpty else { return nil }
            return SystemDataEntry(id: "snapshots", title: "Time Machine local snapshots (\(snapshots.count))", size: nil,
                                   explanation: "Hourly snapshots Time Machine keeps on this Mac between backups.",
                                   advice: "macOS deletes them automatically when space is needed, or after 24 hours.",
                                   link: nil, symbol: "clock.arrow.circlepath")
        }

        var entries = [SystemDataEntry?](repeating: nil, count: jobs.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            let entry = jobs[i]()
            lock.lock(); entries[i] = entry; lock.unlock()
        }
        return entries.compactMap { $0 }.sorted { ($0.size ?? -1) > ($1.size ?? -1) }
    }
}
