import Foundation

public enum RemovalMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case moveToTrash
    case deletePermanently

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .moveToTrash: return "Move to Trash (recoverable)"
        case .deletePermanently: return "Delete immediately"
        }
    }
}

public struct CleanOutcome: Sendable, Identifiable {
    public struct Failure: Sendable, Identifiable, Hashable {
        public let id = UUID()
        public let path: String
        public let reason: String
    }

    public let id = UUID()
    public var deletedBytes: Int64 = 0
    public var trashedBytes: Int64 = 0
    public var removedIDs: Set<String> = []
    public var failures: [Failure] = []
    /// Items DiskCleanerX just moved to the Trash: (location in the Trash, size).
    public var trashed: [(url: URL, size: Int64)] = []

    public init() {}
}

/// Removes items that the user selected. Every item is re-validated right before removal,
/// so nothing that changed since the scan (new symlink, app started, …) can slip through.
public struct Cleaner: Sendable {
    public let home: URL
    public let safety: SafetyGuard
    public let logURL: URL
    public let history: HistoryStore

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, exclusions: [String] = []) {
        self.home = home
        self.safety = SafetyGuard(home: home, exclusions: exclusions)
        self.logURL = home.appendingPathComponent("Library/Logs/DiskCleanerX/cleanup.log")
        self.history = HistoryStore(home: home)
    }

    public func clean(_ items: [CleanItem], mode: RemovalMode, running: RunningSoftware,
                      progress: (Double) -> Void = { _ in }) -> CleanOutcome {
        var outcome = CleanOutcome()
        var session = HistorySession(date: Date(), mode: mode.rawValue, entries: [])
        let fm = FileManager.default
        var log = ["", "=== Cleanup \(ISO8601DateFormatter().string(from: Date())) – mode: \(mode.rawValue) ==="]

        func refuse(_ item: CleanItem, _ why: String) {
            outcome.failures.append(.init(path: item.url.path, reason: why))
            session.entries.append(HistoryEntry(path: item.url.path, name: item.name, size: item.size,
                                                action: .skipped, trashPath: nil, detail: why))
            log.append("SKIP   \(item.url.path) – \(why)")
        }

        for (index, item) in items.enumerated() {
            defer { progress(Double(index + 1) / Double(max(items.count, 1))) }

            // Tool cleanups run the tool's own command; DiskCleanerX deletes nothing itself.
            if let action = item.action {
                if let why = InUsePolicy.reason(entryName: "", root: action.asRoot, running: running) {
                    refuse(item, why); continue
                }
                if let out = Shell.execute(action.executable, action.arguments, timeout: 900,
                                           environment: ["HOMEBREW_NO_AUTO_UPDATE": "1"]), out.succeeded {
                    outcome.deletedBytes += item.size
                    outcome.removedIDs.insert(item.id)
                    session.entries.append(HistoryEntry(path: item.url.path, name: item.name, size: item.size,
                                                        action: .command, trashPath: nil, detail: action.commandLine))
                    log.append("RUN    \(action.commandLine)")
                } else {
                    outcome.failures.append(.init(path: item.name, reason: "“\(action.commandLine)” did not finish successfully"))
                    session.entries.append(HistoryEntry(path: item.url.path, name: item.name, size: 0, action: .failed,
                                                        trashPath: nil, detail: action.commandLine))
                    log.append("FAIL   \(action.commandLine)")
                }
                continue
            }

            let isAppBundle = item.category == .uninstall && item.rootPath == Uninstaller.appBundleRoot
            let verdict = isAppBundle ? safety.validateAppBundle(item.url) : safety.validate(item.url, for: item.category)
            if case .denied(let why) = verdict { refuse(item, why); continue }
            if let owner = item.ownerBundleID, running.bundleIDs.contains(owner.lowercased()) {
                refuse(item, "The app is running – quit it first"); continue
            }
            if item.category == .hiddenData || item.category == .uninstall,
               let known = KnownDataFolders.all.first(where: { home.appendingPathComponent($0.path).path == item.url.path }),
               let why = InUsePolicy.reason(entryName: "", root: ScanRoot(known.path, blockingProcesses: known.blockingProcesses,
                                                                         blockingBundleIDs: known.blockingBundleIDs),
                                            running: running) {
                refuse(item, why); continue
            }
            if let root = Catalog.root(item.rootPath, in: item.category),
               let why = InUsePolicy.reason(entryName: Self.ownerEntryName(item, home: home), root: root, running: running) {
                refuse(item, why); continue
            }
            // Never remove a duplicate unless the copy we keep is still there and still the same length.
            if let keep = item.keepPath {
                let keptSize = (try? fm.attributesOfItem(atPath: keep)[.size] as? NSNumber)?.int64Value
                let thisSize = (try? fm.attributesOfItem(atPath: item.url.path)[.size] as? NSNumber)?.int64Value
                guard let keptSize, keptSize == thisSize, keep != item.url.path else {
                    refuse(item, "The copy that should be kept has changed or is missing"); continue
                }
            }

            let category = Catalog.category(item.category)
            // A container can hold an app's documents and settings, so it always goes to the Trash.
            let forceTrash = category.personal || item.rootPath == Catalog.containersRoot
                || item.rootPath == Catalog.groupContainersRoot
            let permanent = !forceTrash && (category.alwaysPermanent || mode == .deletePermanently)
            do {
                if permanent {
                    try fm.removeItem(at: item.url)
                    outcome.deletedBytes += item.size
                    session.entries.append(HistoryEntry(path: item.url.path, name: item.name, size: item.size,
                                                        action: .deleted, trashPath: nil, detail: nil))
                    log.append("DELETE \(item.url.path) (\(item.size) bytes)")
                } else {
                    var resulting: NSURL?
                    try fm.trashItem(at: item.url, resultingItemURL: &resulting)
                    outcome.trashedBytes += item.size
                    if let resulting = resulting as URL? { outcome.trashed.append((resulting, item.size)) }
                    session.entries.append(HistoryEntry(path: item.url.path, name: item.name, size: item.size,
                                                        action: .trashed, trashPath: (resulting as URL?)?.path, detail: nil))
                    log.append("TRASH  \(item.url.path) (\(item.size) bytes)")
                }
                outcome.removedIDs.insert(item.id)
            } catch {
                outcome.failures.append(.init(path: item.url.path, reason: error.localizedDescription))
                session.entries.append(HistoryEntry(path: item.url.path, name: item.name, size: item.size,
                                                    action: .failed, trashPath: nil, detail: error.localizedDescription))
                log.append("FAIL   \(item.url.path) – \(error.localizedDescription)")
            }
        }
        appendToLog(log)
        if !session.entries.isEmpty { history.append(session) }
        return outcome
    }

    /// The folder name that identifies an item's owner: the app folder for web caches
    /// (".../Application Support/Claude/Code Cache" → "Claude"), otherwise the item itself.
    static func ownerEntryName(_ item: CleanItem, home: URL) -> String {
        guard item.category == .webCaches else { return item.url.lastPathComponent }
        let root = home.appendingPathComponent(item.rootPath).path + "/"
        guard item.url.path.hasPrefix(root) else { return item.url.lastPathComponent }
        return String(item.url.path.dropFirst(root.count).split(separator: "/").first ?? "")
    }

    /// Permanently deletes exactly the items DiskCleanerX just moved to the Trash – nothing else in the Trash.
    public func emptyFromTrash(_ trashed: [(url: URL, size: Int64)]) -> (freed: Int64, failures: [CleanOutcome.Failure]) {
        var freed: Int64 = 0
        var failures: [CleanOutcome.Failure] = []
        var log = ["", "=== Empty from Trash \(ISO8601DateFormatter().string(from: Date())) ==="]
        let trashRoot = (SafetyGuard.canonical(home.appendingPathComponent(".Trash").path) ?? "").lowercased()
        var session = HistorySession(date: Date(), mode: "emptyTrash", entries: [])
        for (url, size) in trashed {
            let parent = (SafetyGuard.canonical(url.deletingLastPathComponent().path) ?? "").lowercased()
            guard !trashRoot.isEmpty, parent == trashRoot, safety.validate(url, for: .trash).isAllowed else {
                failures.append(.init(path: url.path, reason: "Not in your Trash any more"))
                continue
            }
            do {
                try FileManager.default.removeItem(at: url)
                freed += size
                session.entries.append(HistoryEntry(path: url.path, name: url.lastPathComponent, size: size,
                                                    action: .deleted, trashPath: nil, detail: "Emptied from Trash"))
                log.append("DELETE \(url.path) (\(size) bytes)")
            } catch {
                failures.append(.init(path: url.path, reason: error.localizedDescription))
                log.append("FAIL   \(url.path) – \(error.localizedDescription)")
            }
        }
        appendToLog(log)
        if !session.entries.isEmpty { history.append(session) }
        return (freed, failures)
    }

    private func appendToLog(_ lines: [String]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL)
        }
    }
}

public struct DiskInfo: Sendable, Equatable {
    public var total: Int64
    /// Space available including purgeable space macOS can free on demand.
    public var available: Int64
    /// Space that is free right now.
    public var free: Int64

    public var used: Int64 { max(total - available, 0) }
    public var purgeable: Int64 { max(available - free, 0) }
    public var availableFraction: Double { total > 0 ? Double(available) / Double(total) : 1 }

    public static func current() -> DiskInfo {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey,
                                                        .volumeAvailableCapacityForImportantUsageKey,
                                                        .volumeAvailableCapacityKey])
        let total = Int64(values?.volumeTotalCapacity ?? 0)
        let free = Int64(values?.volumeAvailableCapacity ?? 0)
        let available = values?.volumeAvailableCapacityForImportantUsage ?? free
        return DiskInfo(total: total, available: available, free: free)
    }
}

public extension Int64 {
    var formattedBytes: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
