import AppKit

/// A cleanup performed by a developer tool's own official command – DiskCleanerX never deletes these files itself.
public struct ToolAction: Sendable, Hashable, Codable {
    public let id: String
    public let executable: String
    public let arguments: [String]
    public let blockingProcesses: [String]
    public let blockingArguments: [String]
    public let blockingBundleIDs: [String]

    public var commandLine: String {
        ([(executable as NSString).lastPathComponent] + arguments).joined(separator: " ")
    }

    var asRoot: ScanRoot {
        ScanRoot(executable, blockingProcesses: blockingProcesses, blockingArguments: blockingArguments,
                 blockingBundleIDs: blockingBundleIDs)
    }
}

public enum ToolCleanups {
    static func scan(home: URL, running: RunningSoftware, counter: ScanCounter) -> CategoryResult {
        var result = CategoryResult(category: .toolCleanups)
        // Ask Docker once. Installed but not answering means Docker Desktop is not running.
        let docker = dockerPath
        let dockerUsage = docker.flatMap { dockerReclaimable($0) }
        if docker != nil && dockerUsage == nil { result.notice = .dockerNotRunning }
        let detectors: [() -> (CleanItem?, SkippedItem?)] = [
            { homebrew(running: running) },
            { simulators(home: home, running: running, counter: counter) },
            { dockerBuildCache(docker, dockerUsage, running: running) },
            { dockerUnusedImages(docker, dockerUsage, running: running) },
            { goModules(running: running, counter: counter) },
        ]
        // Run the (sometimes slow) detections in parallel.
        var outputs = [(CleanItem?, SkippedItem?)](repeating: (nil, nil), count: detectors.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: detectors.count) { i in
            let output = detectors[i]()
            lock.lock(); outputs[i] = output; lock.unlock()
        }
        for (item, skipped) in outputs {
            if let item { result.items.append(item) }
            if let skipped { result.skipped.append(skipped) }
        }
        let runtimes = simulatorRuntimes(running: running)
        result.items += runtimes.items
        result.skipped += runtimes.skipped
        result.items.sort { $0.size > $1.size }
        return result
    }

    // MARK: Simulator runtimes

    struct SimRuntime: Equatable {
        let identifier: String
        let platform: String
        let version: String
        let build: String
        let size: Int64
        let deletable: Bool
    }

    /// Parses `xcrun simctl runtime list -j` (a dictionary of runtimes keyed by UUID).
    static func parseRuntimes(_ data: Data) -> [SimRuntime] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return json.values.compactMap { value -> SimRuntime? in
            guard let r = value as? [String: Any], let id = r["identifier"] as? String else { return nil }
            let platformID = (r["platformIdentifier"] as? String ?? "").lowercased()
            let platform = platformID.contains("iphone") ? "iOS" : platformID.contains("watch") ? "watchOS"
                : platformID.contains("appletv") ? "tvOS" : platformID.contains("xr") ? "visionOS" : "Simulator"
            let size = (r["sizeBytes"] as? NSNumber)?.int64Value ?? 0
            return SimRuntime(identifier: id, platform: platform, version: r["version"] as? String ?? "",
                              build: r["build"] as? String ?? "", size: size, deletable: r["deletable"] as? Bool ?? false)
        }
        .sorted { $0.size > $1.size }
    }

    static func simulatorRuntimes(running: RunningSoftware) -> (items: [CleanItem], skipped: [SkippedItem]) {
        guard let dev = Shell.execute("/usr/bin/xcode-select", ["-p"], timeout: 10), dev.succeeded,
              dev.text.contains(".app/Contents/Developer"),
              let out = Shell.execute("/usr/bin/xcrun", ["simctl", "runtime", "list", "-j"], timeout: 60), out.succeeded
        else { return ([], []) }
        var items: [CleanItem] = [], skipped: [SkippedItem] = []
        for runtime in parseRuntimes(out.stdout) where runtime.deletable && runtime.size > 0 {
            let action = ToolAction(id: "simctl-runtime-delete-\(runtime.identifier)", executable: "/usr/bin/xcrun",
                                    arguments: ["simctl", "runtime", "delete", runtime.identifier],
                                    blockingProcesses: ["launchd_sim", "xcodebuild"], blockingArguments: [],
                                    blockingBundleIDs: ["com.apple.iphonesimulator", "com.apple.dt.Xcode"])
            let title = "\(runtime.platform) \(runtime.version) Simulator (\(runtime.build))"
            if let skip = busy(action, running, title: title, size: runtime.size) { skipped.append(skip); continue }
            items.append(item(action, title: title, size: runtime.size,
                              note: "Needed to run apps on \(runtime.platform) \(runtime.version) in the Simulator – download it again in Xcode → Settings → Components",
                              preselect: false))
        }
        return (items, skipped)
    }

    private static func item(_ action: ToolAction, title: String, size: Int64, note: String, preselect: Bool) -> CleanItem {
        CleanItem(url: URL(fileURLWithPath: action.executable), category: .toolCleanups, rootPath: "",
                  size: size, lastModified: nil, note: note, preselect: preselect,
                  displayName: title, action: action)
    }

    /// Checks whether the tool is busy right now.
    private static func busy(_ action: ToolAction, _ running: RunningSoftware, title: String, size: Int64)
        -> SkippedItem? {
        guard let why = InUsePolicy.reason(entryName: "", root: action.asRoot, running: running) else { return nil }
        return SkippedItem(url: URL(fileURLWithPath: action.executable), size: size, reason: why, displayName: title,
                           inUse: true, blockingApps: InUsePolicy.blockingApps(entryName: "", root: action.asRoot, running: running))
    }

    // MARK: Homebrew

    static func homebrew(running: RunningSoftware) -> (CleanItem?, SkippedItem?) {
        guard let brew = Shell.firstExisting(["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]) else { return (nil, nil) }
        let action = ToolAction(id: "brew-cleanup", executable: brew, arguments: ["cleanup"],
                                blockingProcesses: [], blockingArguments: ["Homebrew/Library", "brew.rb"],
                                blockingBundleIDs: [])
        let title = "Homebrew: old versions and downloads"
        if let skipped = busy(action, running, title: title, size: 0) { return (nil, skipped) }
        let env = ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_ANALYTICS": "1"]
        guard let out = Shell.execute(brew, ["cleanup", "--dry-run"], timeout: 120, environment: env), out.succeeded else {
            return (nil, nil)
        }
        let size = parseBrewFreeable(out.text)
        guard size > 0 else { return (nil, nil) }
        return (item(action, title: title, size: size, note: "Runs “brew cleanup”", preselect: true), nil)
    }

    /// "==> This operation would free approximately 1.2GB of disk space."
    static func parseBrewFreeable(_ text: String) -> Int64 {
        guard let range = text.range(of: #"free approximately ([0-9.]+)\s*([KMGT]?B)"#, options: .regularExpression) else {
            return 0
        }
        let match = String(text[range]).replacingOccurrences(of: "free approximately", with: "")
        return parseSize(match)
    }

    // MARK: Simulators

    static func simulators(home: URL, running: RunningSoftware, counter: ScanCounter) -> (CleanItem?, SkippedItem?) {
        // Only use simctl when full Xcode is selected; otherwise xcrun could pop up an installer dialog.
        guard let dev = Shell.execute("/usr/bin/xcode-select", ["-p"], timeout: 10), dev.succeeded,
              dev.text.contains(".app/Contents/Developer"),
              let out = Shell.execute("/usr/bin/xcrun", ["simctl", "list", "devices", "unavailable", "-j"], timeout: 60),
              out.succeeded,
              let json = try? JSONSerialization.jsonObject(with: out.stdout) as? [String: Any],
              let runtimes = json["devices"] as? [String: [[String: Any]]] else { return (nil, nil) }
        let udids = runtimes.values.flatMap { $0 }.compactMap { $0["udid"] as? String }
        guard !udids.isEmpty else { return (nil, nil) }
        let devices = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices")
        let size = udids.reduce(Int64(0)) { $0 + DiskScanner.measure(devices.appendingPathComponent($1), counter: counter).size }
        let action = ToolAction(id: "simctl-delete-unavailable", executable: "/usr/bin/xcrun",
                                arguments: ["simctl", "delete", "unavailable"],
                                blockingProcesses: ["launchd_sim", "xcodebuild"], blockingArguments: [],
                                blockingBundleIDs: ["com.apple.iphonesimulator"])
        let title = "Unavailable Simulators (\(udids.count))"
        if let skipped = busy(action, running, title: title, size: size) { return (nil, skipped) }
        guard size > 0 else { return (nil, nil) }
        return (item(action, title: title, size: size,
                     note: "Simulators whose OS version is no longer installed – runs “xcrun simctl delete unavailable”",
                     preselect: true), nil)
    }

    // MARK: Docker

    static var dockerPath: String? {
        Shell.firstExisting([NSHomeDirectory() + "/.docker/bin/docker", "/usr/local/bin/docker", "/opt/homebrew/bin/docker",
                             "/Applications/Docker.app/Contents/Resources/bin/docker"])
    }

    /// Docker's own accounting (`docker system df`): reclaimable bytes per type
    /// ("Build Cache", "Images", "Containers", "Local Volumes"). Nil when Docker is not running.
    static func dockerReclaimable(_ docker: String) -> [String: Int64]? {
        guard let out = Shell.execute(docker, ["system", "df", "--format", "{{json .}}"], timeout: 30),
              out.succeeded else { return nil }
        return parseDockerDF(out.text)
    }

    static func parseDockerDF(_ text: String) -> [String: Int64] {
        var result: [String: Int64] = [:]
        for line in text.split(separator: "\n") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = obj["Type"] as? String, let reclaimable = obj["Reclaimable"] as? String else { continue }
            result[type] = parseSize(reclaimable.components(separatedBy: " (").first ?? "")
        }
        return result
    }

    /// True once the Docker engine answers – used while waiting for Docker Desktop to start.
    public static func isDockerRunning() -> Bool {
        guard let docker = dockerPath else { return false }
        return Shell.execute(docker, ["info", "--format", "{{.ServerVersion}}"], timeout: 10)?.succeeded == true
    }

    /// Docker Desktop's app bundle, if installed.
    public static var dockerDesktopURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.docker.docker")
            ?? (FileManager.default.fileExists(atPath: "/Applications/Docker.app") ? URL(fileURLWithPath: "/Applications/Docker.app") : nil)
    }

    static let dockerBlockingArguments = ["docker build", "docker buildx", "docker compose build", "docker pull"]

    static func dockerBuildCache(_ docker: String?, _ reclaimable: [String: Int64]?,
                                 running: RunningSoftware) -> (CleanItem?, SkippedItem?) {
        guard let docker, let reclaimable else { return (nil, nil) }
        let title = "Docker build cache"
        let size = reclaimable["Build Cache"] ?? 0
        let action = ToolAction(id: "docker-builder-prune", executable: docker, arguments: ["builder", "prune", "--all", "--force"],
                                blockingProcesses: ["docker-compose"], blockingArguments: dockerBlockingArguments,
                                blockingBundleIDs: [])
        if let skipped = busy(action, running, title: title, size: size) { return (nil, skipped) }
        guard size > 0 else { return (nil, nil) }
        return (item(action, title: title, size: size,
                     note: "Runs “docker builder prune --all” – only slows the next build; images, containers and volumes are kept",
                     preselect: true), nil)
    }

    static func dockerUnusedImages(_ docker: String?, _ reclaimable: [String: Int64]?,
                                   running: RunningSoftware) -> (CleanItem?, SkippedItem?) {
        guard let docker, let reclaimable else { return (nil, nil) }
        let size = reclaimable["Images"] ?? 0
        let action = ToolAction(id: "docker-image-prune", executable: docker, arguments: ["image", "prune", "--all", "--force"],
                                blockingProcesses: ["docker-compose"], blockingArguments: dockerBlockingArguments,
                                blockingBundleIDs: [])
        let title = "Docker images not used by any container"
        if let skipped = busy(action, running, title: title, size: size) { return (nil, skipped) }
        guard size > 0 else { return (nil, nil) }
        return (item(action, title: title, size: size,
                     note: "Runs “docker image prune --all” – they are downloaded again when needed; containers and volumes are kept",
                     preselect: false), nil)
    }

    // MARK: Go

    static func goModules(running: RunningSoftware, counter: ScanCounter) -> (CleanItem?, SkippedItem?) {
        guard let go = Shell.firstExisting(["/opt/homebrew/bin/go", "/usr/local/go/bin/go", "/usr/local/bin/go"]),
              let out = Shell.execute(go, ["env", "GOMODCACHE"], timeout: 20), out.succeeded else { return (nil, nil) }
        let path = out.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return (nil, nil) }
        let size = DiskScanner.measure(URL(fileURLWithPath: path), counter: counter).size
        let action = ToolAction(id: "go-clean-modcache", executable: go, arguments: ["clean", "-modcache"],
                                blockingProcesses: ["go", "gopls"], blockingArguments: [], blockingBundleIDs: [])
        let title = "Go module cache"
        if let skipped = busy(action, running, title: title, size: size) { return (nil, skipped) }
        guard size > 0 else { return (nil, nil) }
        return (item(action, title: title, size: size, note: "Runs “go clean -modcache” – modules are downloaded again when needed",
                     preselect: false), nil)
    }

    // MARK: Helpers

    /// Parses "1.2GB", "345.6 MB", "12kB", "0B" (decimal units, as used by Docker and Homebrew).
    static func parseSize(_ text: String) -> Int64 {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let range = trimmed.range(of: #"^[0-9.]+"#, options: .regularExpression),
              let number = Double(trimmed[range]) else { return 0 }
        let unit = trimmed[range.upperBound...].trimmingCharacters(in: .whitespaces).uppercased()
        let factor: Double
        switch unit {
        case "KB": factor = 1e3
        case "MB": factor = 1e6
        case "GB": factor = 1e9
        case "TB": factor = 1e12
        default: factor = 1
        }
        return Int64(number * factor)
    }
}
