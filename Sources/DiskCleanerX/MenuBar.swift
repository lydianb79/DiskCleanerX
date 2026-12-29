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
        content.body = "Only \(disk.available.formattedBytes) available. Open DiskCleanerX to free up space safely."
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

/// One-click cleaning of the items a normal scan would select automatically.
struct QuickCleanPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.quickClean {
            case .idle:
                Button { model.quickScan() } label: {
                    Label("Quick Clean…", systemImage: "sparkles")
                }
                .disabled(model.isScanning || model.isCleaning)
                Text("Finds caches, logs and other safe items – never your own files.")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2, reservesSpace: true)
            case .scanning:
                HStack { ProgressView().controlSize(.small); Text("Looking for safe items…") }
            case .ready(let bytes, let count, let summary):
                Text("Clean \(bytes.formattedBytes)?").font(.headline)
                Text("\(count) items · \(summary)").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(3, reservesSpace: true)
                Text(model.removalMode == .moveToTrash ? "Items are moved to the Trash." : "Items are deleted immediately.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Cancel") { model.quickCleanReset() }
                    Spacer()
                    Button("Clean") { model.quickCleanConfirm() }
                        .buttonStyle(.borderedProminent)
                }
                .buttonStyle(.bordered)
            case .cleaning:
                HStack { ProgressView().controlSize(.small); Text("Cleaning…") }
            case .done(let message):
                Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Button("Done") { model.quickCleanReset() }.buttonStyle(.bordered)
            }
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
                Text("DiskCleanerX").font(.headline)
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
            QuickCleanPanel(model: model)
            Divider()
            Button {
                show()
            } label: {
                Label("Open DiskCleanerX", systemImage: "macwindow")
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
        if MainWindow.openAction == nil { MainWindow.openAction = openWindow }
        MainWindow.show()
    }
}
