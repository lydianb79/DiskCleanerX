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

    /// Icon-tile colours: one calm family per group (cleanup = blues/teals, developer = indigo/purple,
    /// your files = warm), so the sidebar reads as a whole instead of a rainbow.
    var tint: Color {
        switch self {
        case .userCaches: return .blue
        case .webCaches: return .cyan
        case .userLogs: return .gray
        case .leftovers: return .teal
        case .xcodeDerivedData: return .indigo
        case .simulatorCaches: return .indigo
        case .xcodeDeviceSupport: return .purple
        case .devPackageCaches: return .purple
        case .toolCleanups: return .indigo
        case .trash: return .gray
        case .installers: return .blue
        case .installerImages: return .teal
        case .oldDownloads: return .orange
        case .largeFiles: return .orange
        case .duplicates: return .pink
        case .hiddenData: return .pink
        case .uninstall: return .red
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @AppStorage("didShowWelcome") private var didShowWelcome = false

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
        .onAppear { MainWindow.openAction = openWindow }
        .sheet(isPresented: $model.showConfirm) {
            ConfirmCleanView()
        }
        .sheet(item: $model.outcome) { outcome in
            ResultView(outcome: outcome)
        }
        .overlay {
            if model.isCleaning {
                CleaningOverlay(progress: model.cleanProgress)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.isCleaning)
        .sheet(isPresented: Binding(get: { !didShowWelcome }, set: { if !$0 { didShowWelcome = true } })) {
            WelcomeView { didShowWelcome = true }
        }
        .tint(Brand.accent)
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
            SidebarLabel(title: "Overview", symbol: "gauge.with.dots.needle.67percent", color: Brand.accent,
                         useBrandGradient: true)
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
                SidebarLabel(title: "Space Lens", symbol: "chart.pie.fill", color: .purple)
                    .tag(Pane.spaceLens)
                SidebarLabel(title: "System Data", symbol: "questionmark.folder.fill", color: .indigo)
                    .tag(Pane.systemData)
                SidebarLabel(title: "Uninstaller", symbol: "xmark.app.fill", color: .red)
                    .tag(Pane.uninstaller)
                SidebarLabel(title: "History", symbol: "clock.arrow.circlepath", color: .gray)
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
        HStack(spacing: 9) {
            IconTile(symbol: category.symbol, color: category.id.tint)
            Text(category.id.sidebarTitle ?? category.title)
                .lineLimit(1)
            Spacer(minLength: 4)
            if model.permissionWaitCategories.contains(category.id) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(.orange)
                    .help("Waiting for you to allow access in a macOS dialog")
            } else if model.isScanning(category.id) {
                ProgressView().controlSize(.mini)
            } else if let result = model.results[category.id] {
                SizeBadge(text: result.items.isEmpty ? "–" : result.totalSize.formattedBytes,
                          highlighted: model.selectionState(category.id) != .none)
            }
            SelectionBox(state: model.selectionState(category.id)) { model.toggleCategory(category.id) }
                .disabled(model.items(category.id).isEmpty || model.isCleaning)
                .opacity(model.items(category.id).isEmpty ? 0.35 : 1)
                .accessibilityLabel("Select all of \(category.title)")
        }
    }
}

/// A sidebar entry with a System Settings–style icon tile.
struct SidebarLabel: View {
    let title: String
    let symbol: String
    var color: Color = Brand.accent
    var useBrandGradient = false

    var body: some View {
        HStack(spacing: 9) {
            IconTile(symbol: symbol, color: color, useBrandGradient: useBrandGradient)
            Text(title).lineLimit(1)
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
            NoticeCard(kind: .warning, symbol: "hand.raised.fill", title: "Waiting for your permission",
                       message: "macOS is asking whether DiskCleanerX may read one of your folders (\(names)). Look for the dialog and click “Allow” – the other categories keep scanning meanwhile.") {
                EmptyView()
            }
        }
    }
}

struct CleaningOverlay: View {
    let progress: Double

    var body: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.25)).ignoresSafeArea()
            VStack(spacing: 16) {
                ZStack {
                    ProgressRing(progress: progress, lineWidth: 9)
                    Text("\(Int(progress * 100))%").font(.statValue)
                }
                .frame(width: 96, height: 96)
                Text("Cleaning…").font(.headline)
                Text("Every item is checked again before it is removed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(32)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(radius: 20)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Cleaning, \(Int(progress * 100)) percent")
    }
}

/// Shown when Docker Desktop is installed but not running, so its cache cannot be measured yet.
struct DockerNoticeBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.dockerNotRunning || model.dockerStarting {
            NoticeCard(kind: .info, symbol: "shippingbox.fill",
                       title: model.dockerStarting ? "Starting Docker Desktop…" : "Docker Desktop is not running",
                       message: model.dockerStartMessage ?? (model.dockerStarting
                           ? "DiskCleanerX checks Docker's build cache and unused images as soon as its engine is ready."
                           : "Docker's build cache and unused images can only be measured and cleared while Docker is running.")) {
                if model.dockerStarting {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Open Docker Desktop") { model.startDockerAndRescan() }
                        .buttonStyle(.brandSmall)
                        .disabled(model.isScanning || model.isCleaning)
                }
            }
        }
    }
}
