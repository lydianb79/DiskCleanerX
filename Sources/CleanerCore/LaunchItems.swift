import Foundation

/// Login and background items (launchd property lists) left behind by apps that are no longer installed.
///
/// An item only counts as orphaned with clear evidence – all of these must hold:
/// * its label (and every associated bundle ID) is a third-party reverse-DNS ID no installed app,
///   plug-in or extension claims – Apple's own items are never listed,
/// * it names the program it starts, as an absolute path,
/// * that program no longer exists, **or** it is a privileged helper (`/Library/PrivilegedHelperTools`),
///   which only ever exists to serve an app.
/// Anything else – for example a Homebrew service whose program is still there – is left alone.
public enum LaunchItems {
    /// Per-user login items: inside the home folder, so DiskCleanerX can move them to the Trash.
    public static let userRoot = "Library/LaunchAgents"
    /// System-wide items: they need an administrator, so they are only reported.
    public static let systemFolders = ["/Library/LaunchAgents", "/Library/LaunchDaemons"]
    static let privilegedHelpers = "/Library/PrivilegedHelperTools/"

    public struct Orphan: Equatable, Sendable {
        public let label: String
        public let program: String
        public let programExists: Bool

        public var explanation: String {
            programExists
                ? "Helper of “\(label)”, whose app is no longer installed"
                : "Starts \((program as NSString).abbreviatingWithTildeInPath), which no longer exists"
        }
    }

    /// Nil unless the property list at `url` is clearly a leftover (see the type's documentation).
    public static func orphan(at url: URL, isInstalled: (String) -> Bool,
                              fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Orphan? {
        guard url.pathExtension == "plist",
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        let label = (plist["Label"] as? String) ?? url.deletingPathExtension().lastPathComponent
        let associated = plist["AssociatedBundleIdentifiers"] as? [String] ?? []
        let ids = [label] + associated
        // Every ID must be a third-party reverse-DNS ID (never Apple's), and none may be installed.
        guard ids.allSatisfy({ DiskScanner.bundleIdentifier(fromEntry: $0) != nil }),
              !ids.contains(where: isInstalled) else { return nil }
        let program = (plist["Program"] as? String) ?? (plist["ProgramArguments"] as? [String])?.first
        guard let program, program.hasPrefix("/") else { return nil }
        let exists = fileExists(program)
        guard !exists || program.hasPrefix(privilegedHelpers) else { return nil }
        return Orphan(label: label, program: program, programExists: exists)
    }

    /// Orphaned system-wide items, reported for the user to remove (an administrator password is needed).
    static func systemOrphans(isInstalled: (String) -> Bool) -> [SkippedItem] {
        var result: [SkippedItem] = []
        let fm = FileManager.default
        for folder in systemFolders {
            for name in ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).sorted() where name.hasSuffix(".plist") {
                let url = URL(fileURLWithPath: folder).appendingPathComponent(name)
                guard let orphan = orphan(at: url, isInstalled: isInstalled) else { continue }
                let kind = folder.hasSuffix("Daemons") ? "Background service" : "Login item"
                result.append(SkippedItem(url: url, size: nil,
                                          reason: "\(kind) · \(orphan.explanation)", needsAdmin: true))
                if orphan.programExists {
                    let helper = URL(fileURLWithPath: orphan.program)
                    let size = (try? fm.attributesOfItem(atPath: helper.path)[.size] as? NSNumber)?.int64Value
                    result.append(SkippedItem(url: helper, size: size,
                                              reason: "Privileged helper · runs with administrator rights for “\(orphan.label)”",
                                              needsAdmin: true))
                }
            }
        }
        return result
    }
}
