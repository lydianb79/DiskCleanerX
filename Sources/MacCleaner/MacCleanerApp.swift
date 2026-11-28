import SwiftUI
import CleanerCore

@main
enum Entry {
    static func main() {
        if CommandLine.arguments.contains("--dry-run") {
            DryRun.run()
            exit(0)
        }
        MacCleanerApp.main()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// With the menu bar item shown, MacCleaner keeps running after its window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !UserDefaults.standard.bool(forKey: SettingsKey.showMenuBar)
    }
}

struct MacCleanerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @StateObject private var monitor = DiskMonitor()
    @AppStorage(SettingsKey.showMenuBar) private var showMenuBar = true

    var body: some Scene {
        Window("MacCleaner", id: "main") {
            ContentView()
                .environmentObject(model)
        }
        .defaultSize(width: 1120, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Cleanup") {
                Button("Scan") { model.scan() }
                    .keyboardShortcut("r")
                    .disabled(model.isScanning || model.isCleaning)
                Button("Clean Selected…") { model.showConfirm = true }
                    .keyboardShortcut(.delete, modifiers: [.command])
                    .disabled(model.selection.isEmpty || model.isScanning || model.isCleaning)
                Divider()
                Button("Space Lens") { model.pane = .spaceLens }
                    .keyboardShortcut("l")
                Button("History") { model.pane = .history }
                    .keyboardShortcut("y")
            }
        }

        Settings {
            SettingsView()
        }

        MenuBarExtra(isInserted: $showMenuBar) {
            MenuBarContent(monitor: monitor, model: model)
        } label: {
            MenuBarLabel(monitor: monitor)
        }
        .menuBarExtraStyle(.window)
    }
}

/// `MacCleaner --dry-run` prints what a scan would find. It never removes anything.
enum DryRun {
    static func run() {
        let exclusions = UserDefaults.standard.stringArray(forKey: SettingsKey.exclusions) ?? []
        let scanner = DiskScanner(running: RunningSoftware.current(), options: ScanOptions(exclusions: exclusions))
        var total: Int64 = 0
        print("MacCleaner dry run – nothing will be removed\n")
        for category in Catalog.all {
            let result = scanner.scan(category)
            let preselected = result.items.filter(\.preselect).reduce(Int64(0)) { $0 + $1.size }
            total += preselected
            print("\(category.title.padding(toLength: 26, withPad: " ", startingAt: 0)) found \(result.totalSize.formattedBytes.padding(toLength: 10, withPad: " ", startingAt: 0)) items \(String(result.items.count).padding(toLength: 5, withPad: " ", startingAt: 0)) preselected \(preselected.formattedBytes.padding(toLength: 10, withPad: " ", startingAt: 0)) skipped \(result.skipped.count)\(result.accessDenied ? "  (needs Full Disk Access)" : "")")
            let limit = CommandLine.arguments.contains("--all") ? Int.max : 3
            for item in result.items.prefix(limit) {
                print("    \(item.preselect ? "[x]" : "[ ]") \(item.size.formattedBytes.padding(toLength: 10, withPad: " ", startingAt: 0)) \(item.url.path)\(item.note.map { "  – \($0)" } ?? "")")
            }
            for skip in result.skipped.prefix(3) {
                print("    skip \(skip.url.path) – \(skip.reason)")
            }
        }
        print("\nSelected by default: \(total.formattedBytes)")
    }
}
