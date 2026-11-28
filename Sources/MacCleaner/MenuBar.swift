import SwiftUI
import UserNotifications
import CleanerCore

/// Keeps an eye on free space for the menu bar item and the low-space notification.
@MainActor
final class DiskMonitor: ObservableObject {
    @Published var disk = DiskInfo.current()
    private var timer: Timer?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
    }

    var thresholdBytes: Int64 {
        Int64(max(UserDefaults.standard.integer(forKey: SettingsKey.lowSpaceGB), 1)) * 1_000_000_000
    }

    var isLow: Bool { disk.available < thresholdBytes }

    func refresh() {
        disk = .current()
        notifyIfLow()
    }

    private func notifyIfLow() {
        let defaults = UserDefaults.standard
        guard isLow, defaults.bool(forKey: SettingsKey.notifyLowSpace) else { return }
        let last = defaults.double(forKey: "lastLowSpaceNotification")
        guard Date().timeIntervalSince1970 - last > 12 * 3600 else { return }
        defaults.set(Date().timeIntervalSince1970, forKey: "lastLowSpaceNotification")
        let content = UNMutableNotificationContent()
        content.title = "Your disk is almost full"
        content.body = "Only \(disk.available.formattedBytes) available. Open MacCleaner to free up space safely."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "low-space", content: content, trigger: nil))
    }
}

struct MenuBarLabel: View {
    @ObservedObject var monitor: DiskMonitor

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: monitor.isLow ? "externaldrive.fill.badge.exclamationmark" : "internaldrive")
            Text(ByteCountFormatter.string(fromByteCount: monitor.disk.available, countStyle: .file))
        }
    }
}

struct MenuBarContent: View {
    @ObservedObject var monitor: DiskMonitor
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 28, height: 28)
                Text("MacCleaner").font(.headline)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("\(monitor.disk.available.formattedBytes) available")
                        .font(.title3.weight(.semibold).monospacedDigit())
                    Spacer()
                    Text("of \(monitor.disk.total.formattedBytes)").foregroundStyle(.secondary)
                }
                ProgressView(value: 1 - monitor.disk.availableFraction)
                    .tint(monitor.isLow ? .red : .accentColor)
                if monitor.isLow {
                    Label("Space is running low", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.red)
                }
            }
            Divider()
            Button {
                show()
            } label: {
                Label("Open MacCleaner", systemImage: "macwindow")
            }
            Button {
                show()
                model.pane = .overview
                model.scan()
            } label: {
                Label("Scan Now", systemImage: "magnifyingglass")
            }
            .disabled(model.isScanning || model.isCleaning)
            Button {
                show()
                model.pane = .spaceLens
            } label: {
                Label("Space Lens", systemImage: "chart.pie")
            }
            Divider()
            HStack {
                SettingsLink { Text("Settings…") }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .buttonStyle(.borderless)
        .padding(14)
        .frame(width: 280)
        .onAppear { monitor.refresh() }
    }

    private func show() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
