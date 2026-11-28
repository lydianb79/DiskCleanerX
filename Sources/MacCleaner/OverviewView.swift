import SwiftUI
import CleanerCore

struct OverviewView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                PermissionWaitBanner()
                DockerNoticeBanner()
                if model.needsFullDiskAccess && !model.isScanning { FullDiskAccessBanner() }
                DiskUsageCard(disk: model.disk, selected: model.selectedBytes)
                actionCard
                if model.hasScanned || model.isScanning {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 14)], spacing: 14) {
                        ForEach(Catalog.all) { CategoryCard(category: $0) }
                    }
                }
                SafetyCard()
            }
            .padding(28)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Overview")
    }

    private var header: some View {
        HStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 4) {
                Text("MacCleaner")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                Text("Free up disk space – safely. Only regenerable files are removed, and you review everything first.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var actionCard: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                if model.isScanning {
                    Text("Scanning… \(model.filesScanned.formatted()) files")
                        .font(.title2.weight(.semibold).monospacedDigit())
                    Text("Still working on: \(model.scanningTitles.joined(separator: ", "))")
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Text("Found \(model.foundBytes.formattedBytes) so far. Nothing is changed while scanning.")
                        .foregroundStyle(.secondary)
                } else if model.hasScanned {
                    Text("\(model.selectedBytes.formattedBytes) selected")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                    Text("\(model.foundBytes.formattedBytes) found in total. Open a category on the left to review individual items.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Ready to scan")
                        .font(.title2.weight(.semibold))
                    Text("Scanning only reads your disk – nothing is removed until you confirm.")
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.isScanning {
                ProgressView().controlSize(.large)
                Button("Stop") { model.cancelScan() }
                    .controlSize(.large)
            } else if model.hasScanned {
                Button { model.scan() } label: {
                    Label("Scan Again", systemImage: "magnifyingglass")
                }
                .controlSize(.large)
                .disabled(model.isCleaning)
                Button { model.showConfirm = true } label: {
                    Label("Clean…", systemImage: "sparkles").frame(minWidth: 110)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(model.selection.isEmpty || model.isCleaning)
            } else {
                Button { model.scan() } label: {
                    Label("Scan", systemImage: "magnifyingglass").frame(minWidth: 110)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct DiskUsageCard: View {
    let disk: DiskInfo
    let selected: Int64

    var body: some View {
        let total = max(Double(disk.total), 1)
        let usedOther = Double(max(disk.used - selected, 0))
        let sel = Double(min(selected, disk.used))
        let purgeable = Double(disk.purgeable)
        let free = Double(disk.free)

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Macintosh HD", systemImage: "internaldrive")
                    .font(.headline)
                Spacer()
                Text("\(disk.available.formattedBytes) available of \(disk.total.formattedBytes)")
                    .foregroundStyle(.secondary)
                    .font(.callout.monospacedDigit())
            }
            GeometryReader { geo in
                HStack(spacing: 2) {
                    segment(.blue.gradient, width: geo.size.width * usedOther / total)
                    segment(Color.pink.gradient, width: geo.size.width * sel / total)
                    segment(Color.gray.opacity(0.45).gradient, width: geo.size.width * purgeable / total)
                    segment(Color.green.opacity(0.35).gradient, width: geo.size.width * free / total)
                }
            }
            .frame(height: 18)
            .clipShape(Capsule())
            HStack(spacing: 18) {
                legend(.blue, "Used", Int64(usedOther))
                legend(.pink, "Selected for cleaning", Int64(sel))
                legend(.gray, "Purgeable (macOS frees this itself)", disk.purgeable)
                legend(.green, "Free", disk.free)
            }
            .font(.caption)
        }
        .padding(20)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }

    private func segment<S: ShapeStyle>(_ style: S, width: Double) -> some View {
        Rectangle().fill(style).frame(width: max(width, 0))
    }

    private func legend(_ color: Color, _ title: String, _ value: Int64) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).foregroundStyle(.secondary)
            Text(value.formattedBytes).monospacedDigit()
        }
    }
}

struct CategoryCard: View {
    @EnvironmentObject var model: AppModel
    let category: CleanCategory

    var body: some View {
        Button { model.pane = .category(category.id) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: category.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(category.id.tint.gradient, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 3) {
                    Text(category.title).font(.headline)
                    if model.isScanning(category.id) {
                        Text("Scanning…").foregroundStyle(.secondary)
                    } else if let result = model.results[category.id] {
                        Text(result.items.isEmpty ? "Nothing to clean" : "\(result.totalSize.formattedBytes) found")
                            .foregroundStyle(.secondary)
                        let inUse = model.inUseBytes(category.id)
                        if inUse >= 10_000_000 {
                            Text("\(inUse.formattedBytes) in use").foregroundStyle(.orange)
                        }
                        if result.notice == .dockerNotRunning {
                            Text("Docker Desktop not running").foregroundStyle(.cyan)
                        }
                        let sel = model.selectedBytes(category.id)
                        if sel > 0 {
                            Text("\(sel.formattedBytes) selected").foregroundStyle(Color.accentColor)
                        }
                    } else {
                        Text("Waiting…").foregroundStyle(.tertiary)
                    }
                }
                .font(.callout)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

struct SafetyCard: View {
    private let points: [(String, String)] = [
        ("lock.shield", "Only works inside your home folder, in a fixed list of cache, log and download locations. System files are never touched."),
        ("app.badge.checkmark", "Files of apps and tools that are currently running are skipped, and re-checked right before removal."),
        ("icloud", "iCloud, CloudKit, keychains and Apple system caches are always protected."),
        ("arrow.uturn.backward", "By default everything is moved to the Trash, so you can undo. Every action is logged."),
        ("hand.raised", "No administrator password, no helper tools, no “language file” removal that would break app signatures."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Built for safety", systemImage: "checkmark.shield.fill")
                .font(.headline)
                .foregroundStyle(.green)
            ForEach(points, id: \.1) { icon, text in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: icon).frame(width: 20).foregroundStyle(.secondary)
                    Text(text)
                }
                .font(.callout)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.green.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct FullDiskAccessBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.lock.fill").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Some locations could not be read").font(.headline)
                Text("macOS protects a few folders such as the Trash. Grant MacCleaner Full Disk Access in System Settings to include them, then scan again.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Settings") { model.openFullDiskAccessSettings() }
        }
        .padding(16)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
    }
}
