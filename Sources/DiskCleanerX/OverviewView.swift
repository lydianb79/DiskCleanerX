import SwiftUI
import CleanerCore

struct OverviewView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("hideFullDiskAccessBanner") private var hideFullDiskAccessBanner = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.gap) {
                hero
                // The stable notice first; notices that appear during a scan go below it, so nothing jumps.
                if model.needsFullDiskAccess && !hideFullDiskAccessBanner { FullDiskAccessBanner() }
                PermissionWaitBanner()
                DockerNoticeBanner()
                DiskStats(disk: model.disk, selected: model.selectedBytes)
                SafetyCard()
            }
            .padding(Metrics.page)
            .frame(maxWidth: 940)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Overview")
    }

    // MARK: Hero

    private var hero: some View {
        HStack(alignment: .center, spacing: 36) {
            DiskGauge(disk: model.disk, selected: model.selectedBytes, scanning: model.isScanning)
                .frame(width: 210, height: 210)
            VStack(alignment: .leading, spacing: 10) {
                Text(eyebrow)
                    .font(.caption.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.heroTitle)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: title)
                Text(subtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                actions.padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.background.secondary)
                .overlay(alignment: .topTrailing) {
                    // A soft brand glow behind the hero.
                    Circle()
                        .fill(Brand.gradient)
                        .frame(width: 320, height: 320)
                        .blur(radius: 90)
                        .opacity(0.22)
                        .offset(x: 80, y: -120)
                        .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.separator, lineWidth: 0.5)
        }
    }

    private var eyebrow: String {
        if model.isScanning { return "Scanning – nothing is changed" }
        if model.hasScanned { return "Scan complete" }
        return "DiskCleanerX"
    }

    private var title: String {
        if model.isScanning { return "Looking for space…" }
        if model.hasScanned {
            return model.selection.isEmpty ? "Nothing selected" : "\(model.selectedBytes.formattedBytes) ready to clean"
        }
        return "Free up space, safely"
    }

    private var subtitle: String {
        if model.isScanning {
            return "\(model.filesScanned.formatted()) files checked · \(model.foundBytes.formattedBytes) found so far"
        }
        if model.hasScanned {
            return "\(model.foundBytes.formattedBytes) found in total. Review any category on the left – your own files are never selected automatically."
        }
        return "DiskCleanerX only removes data your Mac can rebuild, and you review everything first. Scanning only reads your disk."
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 10) {
            if model.isScanning {
                Button("Stop Scan") { model.cancelScan() }
                    .controlSize(.large)
            } else if model.hasScanned {
                Button {
                    model.showConfirm = true
                } label: {
                    Label("Clean \(model.selectedBytes.formattedBytes)", systemImage: "sparkles")
                }
                .buttonStyle(.brand)
                .disabled(model.selection.isEmpty || model.isCleaning)
                Button("Scan Again") { model.scan() }
                    .controlSize(.large)
                    .disabled(model.isCleaning)
            } else {
                Button {
                    model.scan()
                } label: {
                    Label("Scan My Mac", systemImage: "magnifyingglass")
                }
                .buttonStyle(.brand)
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: Disk gauge

/// Ring showing used space, what is selected for cleaning, purgeable and free space; spins while scanning.
struct DiskGauge: View {
    let disk: DiskInfo
    let selected: Int64
    let scanning: Bool

    var body: some View {
        let total = max(Double(disk.total), 1)
        let usedOther = Double(max(disk.used - selected, 0)) / total
        let sel = Double(min(selected, disk.used)) / total
        let purgeable = Double(disk.purgeable) / total
        let line: CGFloat = 18

        ZStack {
            Circle().stroke(.quaternary, lineWidth: line)
            arc(from: 0, to: usedOther, style: AnyShapeStyle(Color.secondary.opacity(0.55)), line: line)
            arc(from: usedOther, to: usedOther + sel, style: AnyShapeStyle(Brand.ringGradient), line: line)
            arc(from: usedOther + sel, to: usedOther + sel + purgeable,
                style: AnyShapeStyle(Color.secondary.opacity(0.22)), line: line)
            if scanning {
                TimelineView(.animation) { context in
                    let angle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6 * 360
                    Circle()
                        .trim(from: 0, to: 0.22)
                        .stroke(Brand.ringGradient, style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.degrees(angle - 90))
                }
            }
            VStack(spacing: 2) {
                Text(disk.available.formattedBytes)
                    .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                Text("available").font(.callout).foregroundStyle(.secondary)
                Text("of \(disk.total.formattedBytes)").font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(line / 2)
        .animation(.easeInOut(duration: 0.5), value: selected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Disk: \(disk.available.formattedBytes) available of \(disk.total.formattedBytes)")
    }

    private func arc(from: Double, to: Double, style: AnyShapeStyle, line: CGFloat) -> some View {
        Circle()
            .trim(from: max(from, 0), to: max(min(to, 1), from))
            .stroke(style, style: StrokeStyle(lineWidth: line, lineCap: .butt))
            .rotationEffect(.degrees(-90))
    }
}

// MARK: Stats

struct DiskStats: View {
    let disk: DiskInfo
    let selected: Int64

    var body: some View {
        let usedOther = max(disk.used - selected, 0)
        HStack(spacing: 12) {
            stat("Used", usedOther, AnyShapeStyle(Color.secondary.opacity(0.55)))
            stat("Selected", min(selected, disk.used), AnyShapeStyle(Brand.gradient))
            stat("Purgeable", disk.purgeable, AnyShapeStyle(Color.secondary.opacity(0.22)),
                 help: "Space macOS frees by itself when needed")
            stat("Free", disk.free, AnyShapeStyle(.quaternary))
        }
    }

    private func stat(_ title: String, _ value: Int64, _ style: AnyShapeStyle, help: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(style).frame(width: 9, height: 9)
                Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            Text(value.formattedBytes).font(.statValue).contentTransition(.numericText())
        }
        .card(padding: 14)
        .help(help ?? title)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Safety

struct SafetyCard: View {
    private let points: [(String, String, String)] = [
        ("house.fill", "Home folder only", "A fixed list of cache, log and download locations. System files are never touched."),
        ("app.badge.checkmark.fill", "Nothing in use", "Files of running apps are skipped, and everything is re-checked right before removal."),
        ("lock.icloud.fill", "Protected data", "iCloud, keychains, backups and Apple system data are always left alone."),
        ("arrow.uturn.backward.circle.fill", "Undo anytime", "By default everything goes to the Trash, and History can put it back."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Built for safety", systemImage: "checkmark.shield.fill")
                .font(.headline)
                .foregroundStyle(.green)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 18, alignment: .topLeading),
                                GridItem(.flexible(), spacing: 18, alignment: .topLeading)],
                      alignment: .leading, spacing: 14) {
                ForEach(points, id: \.1) { icon, title, text in
                    HStack(alignment: .top, spacing: 10) {
                        IconTile(symbol: icon, color: .green, size: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.callout.weight(.semibold))
                            Text(text).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .card()
    }
}

struct FullDiskAccessBanner: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("hideFullDiskAccessBanner") private var hide = false

    var body: some View {
        NoticeCard(kind: .info, symbol: "lock.fill", title: "Optional: Full Disk Access",
                   message: "DiskCleanerX works without it. With it, the Trash is included and Mail, Messages and iPhone backups can be measured. After turning it on, quit and reopen DiskCleanerX.") {
            HStack(spacing: 8) {
                Button("Not Now") { hide = true }
                Button("Open Settings") { model.openFullDiskAccessSettings() }
                    .buttonStyle(.brandSmall)
            }
        }
    }
}
