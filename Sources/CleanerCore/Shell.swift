import Foundation

enum Shell {
    struct Output {
        let status: Int32
        let stdout: Data
        var text: String { String(decoding: stdout, as: UTF8.self) }
        var succeeded: Bool { status == 0 }
    }

    /// Directories where command line tools usually live; GUI apps start with a minimal PATH.
    static let toolPath = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/local/go/bin",
                           NSHomeDirectory() + "/.docker/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        .joined(separator: ":")

    /// Runs a program and returns its output, or nil if it could not be started or timed out.
    static func execute(_ executable: String, _ arguments: [String], timeout: TimeInterval = 30,
                        environment: [String: String] = [:]) -> Output? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = toolPath
        env.merge(environment) { $1 }
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        // Read on a background queue so a chatty process can never block on a full pipe.
        var data = Data()
        let readDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            readDone.signal()
        }
        if readDone.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = readDone.wait(timeout: .now() + 2)
            return nil
        }
        process.waitUntilExit()
        return Output(status: process.terminationStatus, stdout: data)
    }

    static func lines(_ executable: String, _ arguments: [String]) -> [String] {
        guard let out = execute(executable, arguments, timeout: 10), out.succeeded else { return [] }
        return out.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Paths of disk images that are currently mounted.
    static func mountedImagePaths() -> Set<String> {
        guard let out = execute("/usr/bin/hdiutil", ["info", "-plist"], timeout: 10), out.succeeded,
              let plist = try? PropertyListSerialization.propertyList(from: out.stdout, format: nil) as? [String: Any],
              let images = plist["images"] as? [[String: Any]] else { return [] }
        return Set(images.compactMap { ($0["image-path"] as? String)?.lowercased() })
    }

    static func firstExisting(_ paths: [String]) -> String? {
        paths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// Thread-safe counter of files looked at, so the UI can show live progress.
public final class ScanCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    public init() {}

    public var count: Int {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func add(_ n: Int) {
        guard n > 0 else { return }
        lock.lock(); value += n; lock.unlock()
    }
}
