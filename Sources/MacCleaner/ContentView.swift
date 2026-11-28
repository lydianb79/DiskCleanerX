import SwiftUI
import CleanerCore

extension CategoryID {
    /// Shorter names for the sidebar, so the size next to them always fits (full names stay in each header).
    var sidebarTitle: String? {
        switch self {
        case .devPackageCaches: return "Package Caches"
        case .toolCleanups: return "Dev Tool Cleanups"
        case .installerImages: return "VM & OS Images"
        case .hiddenData: return "Hidden App Data"
        default: return nil
        }
    }

    var tint: Color {
        switch self {
        case .userCaches: return .blue
        case .userLogs: return .gray
        case .leftovers: return .mint
        case .xcodeDerivedData: return .indigo
        case .simulatorCaches: return .teal
        case .xcodeDeviceSupport: return .purple
        case .devPackageCaches: return .brown
        case .toolCleanups: return .cyan
        case .trash: return .red
        case .installers: return .orange
        case .oldDownloads: return .green
        case .largeFiles: return .pink
        case .duplicates: return .yellow
        case .webCaches: return .teal
        case .installerImages: return .orange
        case .hiddenData: return .purple
        case .uninstall: return .red
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 320, ideal: 350, max: 420)
        } detail: {
            // A NavigationStack gives the detail column a stable root view.
            NavigationStack {
                Group {
                    switch model.pane ?? .overview {
                    case .overview:
                        OverviewView()
                    case .category(let id):
                        CategoryDetailView(category: Catalog.category(id))
                    case .spaceLens:
                        SpaceLensView()
                    case .uninstaller:
                        UninstallerView()
                    case .systemData:
                        SystemDataView()
                    case .history:
                        HistoryView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.isScanning {
                    Button { model.cancelScan() } label: {
                        Label("Stop Scan", systemImage: "stop.circle").labelStyle(.titleAndIcon)
                    }
                } else {
                    Button { model.scan() } label: {
                        Label(model.hasScanned ? "Scan Again" : "Scan", systemImage: "magnifyingglass")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isCleaning)
                    .help("Scan for files that can be removed safely")
                }
                Button { model.showConfirm = true } label: {
                    Label(model.selection.isEmpty ? "Clean" : "Clean \(model.selectedBytes.formattedBytes)",
                          systemImage: "sparkles")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.selection.isEmpty || model.isScanning || model.isCleaning)
            }
        }
        .sheet(isPresented: $model.showConfirm) {
            ConfirmCleanView()
        }
        .sheet(item: $model.outcome) { outcome in
            ResultView(outcome: outcome)
        }
        .overlay {
            if model.isCleaning {
                CleaningOverlay(progress: model.cleanProgress)
            }
        }
        .frame(minWidth: 960, minHeight: 680)
    }
}

// MARK: Sidebar

struct SidebarView: View {
    @EnvironmentObject var model: AppModel

    /// Sidebar lines: Overview, every category, 4 tools and 3 section headers.
    static let lineCount = 1 + Catalog.all.count + 4 + 3

    /// The largest row size at which the whole sidebar fits without scrolling
    /// (measured: small 24 pt, medium 28 pt, large 32 pt per line, plus a little padding).
    static func rowSize(forHeight height: CGFloat) -> SidebarRowSize {
        func fits(_ line: CGFloat) -> Bool { CGFloat(lineCount) * line + 20 <= height }
        if fits(32) { return .large }
        if fits(28) { return .medium }
        return .small
    }

    var body: some View {
        GeometryReader { geo in
            list.environment(\.sidebarRowSize, Self.rowSize(forHeight: geo.size.height))
        }
    }

    private var list: some View {
        List(selection: $model.pane) {
            Label("Overview", systemImage: "gauge.with.dots.needle.33percent")
                .tag(Pane.overview)
            Section("Cleanup") {
                ForEach(Catalog.all.filter { !$0.personal }) { category in
                    CategoryRow(category: category)
                        .tag(Pane.category(category.id))
                }
            }
            Section("Your Files – review only") {
                ForEach(Catalog.all.filter(\.personal)) { category in
                    CategoryRow(category: category)
                        .tag(Pane.category(category.id))
                }
            }
            Section("Tools") {
                Label("Space Lens", systemImage: "chart.pie")
                    .tag(Pane.spaceLens)
                Label("System Data", systemImage: "questionmark.folder")
                    .tag(Pane.systemData)
                Label("Uninstaller", systemImage: "xmark.app")
                    .tag(Pane.uninstaller)
                Label("History", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                    .tag(Pane.history)
            }
        }
        .listStyle(.sidebar)
    }
}

struct CategoryRow: View {
    @EnvironmentObject var model: AppModel
    let category: CleanCategory

    var body: some View {
        HStack(spacing: 8) {
            SelectionBox(state: model.selectionState(category.id)) { model.toggleCategory(category.id) }
                .disabled(model.items(category.id).isEmpty || model.isCleaning)
            Image(systemName: category.symbol)
                .foregroundStyle(category.id.tint)
                .frame(width: 18)
            Text(category.id.sidebarTitle ?? category.title)
                .lineLimit(1)
            Spacer(minLength: 4)
            if model.permissionWaitCategories.contains(category.id) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(.orange)
                    .help("Waiting for you to allow access in a macOS dialog")
            } else if model.isScanning(category.id) {
                ProgressView().controlSize(.small)
            } else if let result = model.results[category.id] {
                Text(result.totalSize.formattedBytes)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct SelectionBox: View {
    let state: SelectionState
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: state == .all ? "checkmark.square.fill" : state == .some ? "minus.square.fill" : "square")
                .foregroundStyle(state == .none ? Color.secondary : Color.accentColor)
                .font(.system(size: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state == .all ? "Deselect category" : "Select category")
    }
}

/// Shown while a scan is stuck behind a macOS privacy dialog.
struct PermissionWaitBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if !model.permissionWaitCategories.isEmpty {
            let names = model.permissionWaitCategories.map { Catalog.category($0).title }.joined(separator: ", ")
            HStack(spacing: 12) {
                Image(systemName: "hand.raised.fill").font(.title2).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Waiting for your permission").font(.headline)
                    Text("macOS is asking whether MacCleaner may read one of your folders (\(names)). Look for the dialog and click “Allow” – the other categories keep scanning meanwhile.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(16)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct CleaningOverlay: View {
    let progress: Double

    var body: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.25)).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView(value: progress)
                    .frame(width: 260)
                Text("Cleaning… \(Int(progress * 100))%")
                    .font(.headline)
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

/// Shown when Docker Desktop is installed but not running, so its cache cannot be measured yet.
struct DockerNoticeBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.dockerNotRunning || model.dockerStarting {
            HStack(spacing: 12) {
                Image(systemName: "shippingbox.circle.fill").font(.title).foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.dockerStarting ? "Starting Docker Desktop…" : "Docker Desktop is not running")
                        .font(.headline)
                    Text(model.dockerStarting
                         ? "MacCleaner checks Docker's build cache and unused images as soon as its engine is ready."
                         : "Docker's build cache and unused images can only be measured and cleared while Docker is running.")
                        .font(.callout).foregroundStyle(.secondary)
                    if let message = model.dockerStartMessage {
                        Text(message).font(.callout).foregroundStyle(.orange)
                    }
                }
                Spacer()
                if model.dockerStarting {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Open Docker Desktop") { model.startDockerAndRescan() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isScanning || model.isCleaning)
                }
            }
            .padding(16)
            .background(.cyan.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
