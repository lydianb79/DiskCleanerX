import SwiftUI
import CleanerCore

@main
enum Entry {
    static func main() {
        if CommandLine.arguments.contains("--dry-run") {
            DryRun.run()
            exit(0)
        }
        LegacySettings.migrate()
        DiskCleanerXApp.main()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        // For screenshots and testing: MC_APPEARANCE=light|dark forces an appearance.
        switch ProcessInfo.processInfo.environment["MC_APPEARANCE"] {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// A click on the Dock icon always brings the main window back. SwiftUI would skip this when the
    /// menu bar item is shown, because macOS counts the item's own windows as "visible windows".
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainWindow.show()
        return false
    }

    /// With the menu bar item shown, DiskCleanerX keeps running after its window is closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !UserDefaults.standard.bool(forKey: SettingsKey.showMenuBar)
    }
}

struct DiskCleanerXApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @StateObject private var monitor = DiskMonitor()
    @AppStorage(SettingsKey.showMenuBar) private var showMenuBar = true

    var body: some Scene {
        Window("DiskCleanerX", id: "main") {
            ContentView()
                .environmentObject(model)
        }
        .defaultSize(width: 1120, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button("About DiskCleanerX") { AboutPanel.show() }
            }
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

/// Finds the main window wherever it went – closed, minimized, or left on a display that is gone – and
/// brings it to the front.
@MainActor
enum MainWindow {
    /// Captured from the main window's view; reopens the window after it was closed.
    static var openAction: OpenWindowAction?

    static var window: NSWindow? {
        NSApp.windows.first { window in
            !(window is NSPanel) && window.identifier?.rawValue.hasPrefix("main") == true
        }
    }

    static func show() {
        if let window = window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            // A window whose frame is on no current screen can never be seen again – centre it.
            if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) { window.center() }
            window.makeKeyAndOrderFront(nil)
        } else {
            openAction?(id: "main")
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// `DiskCleanerX --dry-run` prints what a scan would find. It never removes anything.
enum DryRun {
    static func run() {
        let exclusions = UserDefaults.standard.stringArray(forKey: SettingsKey.exclusions) ?? []
        let scanner = DiskScanner(running: RunningSoftware.current(), options: ScanOptions(exclusions: exclusions))
        var total: Int64 = 0
        print("DiskCleanerX dry run – nothing will be removed\n")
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

/// The standard About window with a short description and a link to the project.
enum AboutPanel {
    static func show() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let credits = NSMutableAttributedString(
            string: "Free up disk space – safely.\nOnly data your Mac can rebuild is removed, and you review everything first.\n\n",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor,
                         .paragraphStyle: paragraph])
        credits.append(NSAttributedString(
            string: "github.com/lydianb79/DiskCleanerX",
            attributes: [.font: NSFont.systemFont(ofSize: 11),
                         .link: URL(string: "https://github.com/lydianb79/DiskCleanerX")!,
                         .paragraphStyle: paragraph]))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate(ignoringOtherApps: true)
    }
}
