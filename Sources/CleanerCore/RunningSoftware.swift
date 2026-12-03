import AppKit

/// A snapshot of what is currently running, used to avoid touching files that are in use.
public struct RunningSoftware: Sendable {
    public var bundleIDs: Set<String>      // lowercased
    public var appNames: Set<String>       // lowercased localized + executable names
    public var vendors: Set<String>        // "google" for com.google.Chrome
    public var processNames: Set<String>   // lowercased executable names of all processes
    public var commandLines: [String]
    /// Running apps: lowercased name → bundle ID (to tell the user which app to quit).
    public var bundleIDsByName: [String: String] = [:]
    /// Running apps: lowercased bundle ID → name as shown to the user ("Xcode").
    public var namesByBundleID: [String: String] = [:]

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
        var byName: [String: String] = [:]
        var byID: [String: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { ids.append(id) }
            if let name = app.localizedName { names.append(name) }
            if let name = app.localizedName, let id = app.bundleIdentifier {
                byName[name.lowercased()] = id
                byID[id.lowercased()] = name
            }
            if let exe = app.executableURL?.lastPathComponent { names.append(exe) }
        }
        let comm = Shell.lines("/bin/ps", ["-axww", "-o", "comm="])
            .map { ($0 as NSString).lastPathComponent }
        let args = Shell.lines("/bin/ps", ["-axww", "-o", "args="])
        var software = RunningSoftware(bundleIDs: ids, appNames: names, processNames: comm, commandLines: args)
        software.bundleIDsByName = byName
        software.namesByBundleID = byID
        return software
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
    /// Bundle IDs of the running apps that block an entry (empty when a command line tool blocks it).
    public static func blockingApps(entryName: String, root: ScanRoot, running: RunningSoftware) -> [String] {
        var apps = root.blockingBundleIDs.filter { running.bundleIDs.contains($0.lowercased()) }
        if root.checkOwningApp, !entryName.isEmpty {
            let name = entryName.lowercased()
            apps += running.bundleIDs.filter { id in
                id == name || name.hasPrefix(id + ".") || id.hasPrefix(name + ".") || InstalledApps.vendor(id) == "com." + name
                    || id.split(separator: ".").dropFirst().first.map(String.init) == name
            }
            if let id = running.bundleIDsByName[name] { apps.append(id) }
        }
        // Also the apps that own a blocking process ("LM Studio" for the LM Studio process).
        for process in root.blockingProcesses {
            if let id = running.bundleIDsByName[process.lowercased()] { apps.append(id) }
        }
        return Array(Set(apps.map { $0.lowercased() })).sorted()
    }

    /// What blocks a whole root right now, in words for the user ("Xcode is open", "xcodebuild is running").
    public static func rootBlocker(_ root: ScanRoot, running: RunningSoftware) -> String? {
        if let id = root.blockingBundleIDs.first(where: { running.bundleIDs.contains($0.lowercased()) }) {
            return "\(running.namesByBundleID[id.lowercased()] ?? id) is open"
        }
        if let p = root.blockingProcesses.first(where: { running.processNames.contains($0.lowercased()) }) {
            return "\(p) is running"
        }
        if let a = root.blockingArguments.first(where: { arg in running.commandLines.contains { $0.contains(arg) } }) {
            return "\(a) is running"
        }
        return nil
    }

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
