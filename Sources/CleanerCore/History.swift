import Foundation

public struct HistoryEntry: Codable, Sendable, Identifiable, Hashable {
    public enum Action: String, Codable, Sendable {
        case trashed, deleted, command, skipped, failed, restored
    }

    public var id: UUID = UUID()
    public let path: String
    public let name: String
    public let size: Int64
    public let action: Action
    /// Where a trashed item ended up, so it can be put back.
    public let trashPath: String?
    public let detail: String?

    public init(path: String, name: String, size: Int64, action: Action, trashPath: String?, detail: String?) {
        self.path = path
        self.name = name
        self.size = size
        self.action = action
        self.trashPath = trashPath
        self.detail = detail
    }
}

public struct HistorySession: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID = UUID()
    public let date: Date
    public let mode: String
    public var entries: [HistoryEntry]

    public init(date: Date, mode: String, entries: [HistoryEntry]) {
        self.date = date
        self.mode = mode
        self.entries = entries
    }

    public var removedBytes: Int64 {
        entries.filter { [.trashed, .deleted, .command].contains($0.action) }.reduce(0) { $0 + $1.size }
    }
}

/// Append-only JSON-lines history in ~/Library/Logs/DiskCleanerX/history.jsonl.
public struct HistoryStore: Sendable {
    public let url: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        url = home.appendingPathComponent("Library/Logs/DiskCleanerX/history.jsonl")
    }

    public func append(_ session: HistorySession) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var data = try? encoder.encode(session) else { return }
        data.append(0x0A)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    /// Newest first.
    public func load() -> [HistorySession] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(HistorySession.self, from: Data($0)) }
            .sorted { $0.date > $1.date }
    }

    /// Moves a trashed item back to where it was. Never overwrites anything.
    public static func putBack(_ entry: HistoryEntry) -> Result<Void, Error> {
        guard entry.action == .trashed, let trashPath = entry.trashPath else {
            return .failure(CocoaError(.fileNoSuchFile))
        }
        let fm = FileManager.default
        let destination = URL(fileURLWithPath: entry.path)
        guard !fm.fileExists(atPath: destination.path) else {
            return .failure(CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: destination.path]))
        }
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: URL(fileURLWithPath: trashPath), to: destination)
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    public static func existsInTrash(_ entry: HistoryEntry) -> Bool {
        guard let trashPath = entry.trashPath else { return false }
        var st = stat()
        return lstat(trashPath, &st) == 0
    }
}

/// Data from before the app was renamed from MacCleaner to DiskCleanerX.
public enum LegacyData {
    /// Moves ~/Library/Logs/MacCleaner (History and the cleanup log) to ~/Library/Logs/DiskCleanerX, once.
    /// Does nothing if there is nothing to move or the new folder already exists.
    @discardableResult
    public static func migrateLogs(home: URL) -> Bool {
        let fm = FileManager.default
        let logs = home.appendingPathComponent("Library/Logs")
        let old = logs.appendingPathComponent("MacCleaner"), new = logs.appendingPathComponent("DiskCleanerX")
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: old.path, isDirectory: &isDir), isDir.boolValue,
              !fm.fileExists(atPath: new.path) else { return false }
        return (try? fm.moveItem(at: old, to: new)) != nil
    }
}
