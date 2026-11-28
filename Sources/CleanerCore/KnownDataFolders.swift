import Foundation

/// A big data folder that belongs to a known app or developer tool, measured and offered as a whole.
public struct KnownDataFolder: Sendable, Hashable {
    public enum Owner: Sendable, Hashable {
        /// Belongs to an app; "installed" when any of these bundle IDs or app names is installed.
        case app(bundleIDs: [String], names: [String])
        /// Belongs to a command line tool; "installed" when one of these executables exists.
        case tool(executables: [String])
        /// The folder *is* the installation (pyenv, nvm, conda …): removing it uninstalls the tool.
        case selfContained(tool: String)
        /// Shared cache of several tools (e.g. Python AI libraries); everything is downloaded again when needed.
        case sharedCache
    }

    /// Relative to the home folder.
    public let path: String
    public let title: String
    public let owner: Owner
    public let contents: String
    /// Processes / apps that use the folder – it is skipped while they run.
    public let blockingProcesses: [String]
    public let blockingBundleIDs: [String]
}

public enum KnownDataFolders {
    static let lmStudio = KnownDataFolder.Owner.app(bundleIDs: ["ai.elementlabs.lmstudio"], names: ["LM Studio"])
    static let androidStudio = KnownDataFolder.Owner.app(bundleIDs: ["com.google.android.studio"], names: ["Android Studio"])

    public static let all: [KnownDataFolder] = [
        KnownDataFolder(path: ".lmstudio", title: "LM Studio", owner: lmStudio,
                        contents: "downloaded AI models, chats and settings",
                        blockingProcesses: ["lms", "LM Studio"], blockingBundleIDs: ["ai.elementlabs.lmstudio"]),
        KnownDataFolder(path: ".cache/lm-studio", title: "LM Studio (older location)", owner: lmStudio,
                        contents: "downloaded AI models",
                        blockingProcesses: ["lms", "LM Studio"], blockingBundleIDs: ["ai.elementlabs.lmstudio"]),
        KnownDataFolder(path: ".ollama", title: "Ollama",
                        owner: .app(bundleIDs: ["com.electron.ollama"], names: ["Ollama"]),
                        contents: "downloaded AI models",
                        blockingProcesses: ["ollama", "Ollama"], blockingBundleIDs: ["com.electron.ollama"]),
        KnownDataFolder(path: ".diffusionbee", title: "DiffusionBee",
                        owner: .app(bundleIDs: ["com.diffusionbee.diffusionbee"], names: ["DiffusionBee"]),
                        contents: "image generation models",
                        blockingProcesses: [], blockingBundleIDs: ["com.diffusionbee.diffusionbee"]),
        KnownDataFolder(path: ".cache/huggingface", title: "Hugging Face cache", owner: .sharedCache,
                        contents: "AI models and datasets downloaded by Python tools – downloaded again when needed",
                        blockingProcesses: ["python", "python3"], blockingBundleIDs: []),
        KnownDataFolder(path: ".cache/torch", title: "PyTorch cache", owner: .sharedCache,
                        contents: "downloaded model weights – downloaded again when needed",
                        blockingProcesses: ["python", "python3"], blockingBundleIDs: []),
        KnownDataFolder(path: ".cache/whisper", title: "Whisper models", owner: .sharedCache,
                        contents: "speech recognition models – downloaded again when needed",
                        blockingProcesses: ["python", "python3", "whisper"], blockingBundleIDs: []),
        KnownDataFolder(path: ".android", title: "Android emulators & settings", owner: androidStudio,
                        contents: "Android emulator images (AVDs) and settings",
                        blockingProcesses: ["qemu-system-aarch64", "adb", "emulator"],
                        blockingBundleIDs: ["com.google.android.studio"]),
        KnownDataFolder(path: "Library/Android/sdk", title: "Android SDK", owner: androidStudio,
                        contents: "Android SDK platforms, build tools and system images",
                        blockingProcesses: ["adb", "emulator", "qemu-system-aarch64", "java"],
                        blockingBundleIDs: ["com.google.android.studio"]),
        KnownDataFolder(path: ".m2/repository", title: "Maven repository", owner: .tool(executables: ["mvn"]),
                        contents: "downloaded Java libraries – downloaded again when needed",
                        blockingProcesses: ["java", "mvn"], blockingBundleIDs: []),
        KnownDataFolder(path: ".nuget/packages", title: "NuGet packages", owner: .tool(executables: ["dotnet"]),
                        contents: "downloaded .NET packages – downloaded again when needed",
                        blockingProcesses: ["dotnet"], blockingBundleIDs: []),
        KnownDataFolder(path: ".bun/install/cache", title: "Bun cache", owner: .tool(executables: ["bun"]),
                        contents: "downloaded JavaScript packages – downloaded again when needed",
                        blockingProcesses: ["bun"], blockingBundleIDs: []),
        KnownDataFolder(path: ".cocoapods/repos", title: "CocoaPods spec repositories", owner: .tool(executables: ["pod"]),
                        contents: "CocoaPods index – downloaded again when needed",
                        blockingProcesses: ["pod", "ruby"], blockingBundleIDs: []),
        KnownDataFolder(path: ".vscode/extensions", title: "VS Code extensions",
                        owner: .app(bundleIDs: ["com.microsoft.VSCode"], names: ["Visual Studio Code"]),
                        contents: "installed editor extensions",
                        blockingProcesses: [], blockingBundleIDs: ["com.microsoft.VSCode"]),
        KnownDataFolder(path: ".cursor/extensions", title: "Cursor extensions",
                        owner: .app(bundleIDs: ["com.todesktop.230313mzl4w4u92"], names: ["Cursor"]),
                        contents: "installed editor extensions",
                        blockingProcesses: [], blockingBundleIDs: ["com.todesktop.230313mzl4w4u92"]),
        KnownDataFolder(path: ".pyenv", title: "pyenv", owner: .selfContained(tool: "pyenv"),
                        contents: "installed Python versions and virtual environments",
                        blockingProcesses: ["python", "python3"], blockingBundleIDs: []),
        KnownDataFolder(path: ".nvm", title: "nvm", owner: .selfContained(tool: "nvm"),
                        contents: "installed Node.js versions and global packages",
                        blockingProcesses: ["node", "npm"], blockingBundleIDs: []),
        KnownDataFolder(path: ".rustup", title: "rustup", owner: .selfContained(tool: "rustup"),
                        contents: "installed Rust toolchains",
                        blockingProcesses: ["cargo", "rustc", "rustup"], blockingBundleIDs: []),
        KnownDataFolder(path: "miniconda3", title: "Miniconda", owner: .selfContained(tool: "conda"),
                        contents: "Conda installation and environments",
                        blockingProcesses: ["python", "python3", "conda"], blockingBundleIDs: []),
        KnownDataFolder(path: "anaconda3", title: "Anaconda", owner: .selfContained(tool: "conda"),
                        contents: "Conda installation and environments",
                        blockingProcesses: ["python", "python3", "conda"], blockingBundleIDs: []),
        KnownDataFolder(path: "miniforge3", title: "Miniforge", owner: .selfContained(tool: "conda"),
                        contents: "Conda installation and environments",
                        blockingProcesses: ["python", "python3", "conda"], blockingBundleIDs: []),
        KnownDataFolder(path: ".conda", title: "Conda environments", owner: .tool(executables: ["conda"]),
                        contents: "Conda environments and package cache",
                        blockingProcesses: ["python", "python3", "conda"], blockingBundleIDs: []),
    ]

    /// Folders that belong to an app (used by the uninstaller).
    public static func folders(forBundleID bundleID: String?, name: String) -> [KnownDataFolder] {
        all.filter { folder in
            guard case .app(let ids, let names) = folder.owner else { return false }
            return ids.contains { $0.lowercased() == bundleID?.lowercased() }
                || names.contains { $0.lowercased() == name.lowercased() }
        }
    }

    /// Where command line tools are usually installed.
    static func toolExists(_ name: String, home: URL) -> Bool {
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", home.path + "/.local/bin", home.path + "/.cargo/bin",
                    home.path + "/.bun/bin", "/usr/local/share/dotnet", home.path + "/.dotnet"]
        return dirs.contains { FileManager.default.isExecutableFile(atPath: $0 + "/" + name) }
    }
}
