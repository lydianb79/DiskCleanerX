import AppKit

/// A snapshot of what is currently running, used to avoid touching files that are in use.
public struct RunningSoftware: Sendable {
    public var bundleIDs: Set<String>      // lowercased
    public var appNames: Set<String>       // lowercased localized + executable names
    public var vendors: Set<String>        // "google" for com.google.Chrome
    public var processNames: Set<String>   // lowercased executable names of all processes
    public var commandLines: [String]

    public init(bundleIDs: [String] = [], appNames: [String] = [],
                processNames: [String] = [], commandLines: [String] = []) {
        self.bundleIDs = Set(bundleIDs.map { $0.lowercased() })
        self.appNames = Set(appNames.map { $0.lowercased() })
        self.processNames = Set(processNames.map { $0.lowercased() })
        self.commandLines = commandLines
        self.vendors = Set(bundleIDs.compactMap { id -> String? in
            let parts = id.lowercased().split(separator: ".")
            guard parts.count >= 3 else { return nil }
            let vendor = String(parts[1])
            return Self.genericVendors.contains(vendor) ? nil : vendor
        })
    }

    static let genericVendors: Set<String> = ["apple", "app", "apps", "example", "company", "my"]

    public static func current() -> RunningSoftware {
        var ids: [String] = []
        var names: [String] = []
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { ids.append(id) }
            if let name = app.localizedName { names.append(name) }
            if let exe = app.executableURL?.lastPathComponent { names.append(exe) }
        }
        let comm = Shell.lines("/bin/ps", ["-axww", "-o", "comm="])
            .map { ($0 as NSString).lastPathComponent }
        let args = Shell.lines("/bin/ps", ["-axww", "-o", "args="])
        return RunningSoftware(bundleIDs: ids, appNames: names, processNames: comm, commandLines: args)
    }

    /// Returns the name of the running app that owns a cache/log entry like
    /// `com.google.Chrome`, `com.google.Chrome.helper`, `Google` or `Firefox`.
    public func owningApp(forEntry entry: String) -> String? {
        var name = entry.lowercased()
        for suffix in [".log", ".savedstate", ".shipit"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        if bundleIDs.contains(name) { return entry }
        if let id = bundleIDs.first(where: { name.hasPrefix($0 + ".") || $0.hasPrefix(name + ".") }) { return id }
        if appNames.contains(name) { return entry }
        if vendors.contains(name) { return entry }
        return nil
    }
}

public enum InUsePolicy {
    /// A human readable reason when an entry must not be touched right now, otherwise nil.
    public static func reason(entryName: String, root: ScanRoot, running: RunningSoftware) -> String? {
        if let p = root.blockingProcesses.first(where: { running.processNames.contains($0.lowercased()) }) {
            return "In use – \(p) is running"
        }
        if let a = root.blockingArguments.first(where: { arg in running.commandLines.contains { $0.contains(arg) } }) {
            return "In use – \(a) is running"
        }
        if let b = root.blockingBundleIDs.first(where: { running.bundleIDs.contains($0.lowercased()) }) {
            return "In use – \(b) is running"
        }
        if root.checkOwningApp, let app = running.owningApp(forEntry: entryName) {
            return "Belongs to a running app (\(app))"
        }
        return nil
    }
}
