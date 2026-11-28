import SwiftUI
import CleanerCore

/// Read-only "where did my disk space go?" browser.
@MainActor
final class SpaceLensModel: ObservableObject {
    @Published var path: [URL] = [FileManager.default.homeDirectoryForCurrentUser]
    @Published var entries: [SpaceLens.Entry] = []
    @Published var loading = false
    @Published var denied = false
    @Published var filesSeen = 0
    /// Items still being measured; shown as rows so one slow or blocked folder never hides the rest.
    @Published var pending: [URL] = []
    @Published var startedAt = Date()
    @Published var now = Date()

    private var cache: [String: [SpaceLens.Entry]] = [:]
    private var task: Task<Void, Never>?
    private var ticker: Timer?

    var current: URL { path.last! }
    var total: Int64 { entries.reduce(0) { $0 + $1.size } }
    var measuring: Bool { !pending.isEmpty }

    /// True when a folder has been waiting long enough that macOS is probably showing a permission dialog.
    func waitsForPermission(_ url: URL) -> Bool {
        SpaceLens.asksPermission(url) && now.timeIntervalSince(startedAt) > 3
    }

    func load(refresh: Bool = false) {
        let folder = current
        if !refresh, let cached = cache[folder.path] {
            entries = cached
            pending = []
            denied = false
            return
        }
        task?.cancel()
        ticker?.invalidate()
        loading = true
        denied = false
        entries = []
        pending = []
        filesSeen = 0
        startedAt = Date()
        let counter = ScanCounter()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.filesSeen = counter.count
                self?.now = Date()
            }
        }
        task = Task {
            let urls = await runBlocking { SpaceLens.list(folder) }
            guard !Task.isCancelled, folder == current else { return }
            guard let urls else {
                denied = true
                loading = false
                ticker?.invalidate()
                return
            }
            let skipped = await runBlocking { SpaceLens.skippedFolders() }
            pending = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            loading = false
            await withTaskGroup(of: SpaceLens.Entry.self) { group in
                for url in urls {
                    group.addTask { await runBlocking { SpaceLens.measure(url, skipped: skipped, counter: counter) } }
                }
                for await entry in group {
                    guard !Task.isCancelled, folder == current else { continue }
                    entries.append(entry)
                    entries.sort { $0.size > $1.size }
                    pending.removeAll { $0 == entry.url }
                }
            }
            ticker?.invalidate()
            guard !Task.isCancelled, folder == current else { return }
            cache[folder.path] = entries
        }
    }

    /// Opens a folder requested from elsewhere (the System Data screen).
    func open(path: String) {
        guard !path.isEmpty else { return }
        self.path = [URL(fileURLWithPath: path)]
        load()
    }

    func open(_ entry: SpaceLens.Entry) {
        guard entry.isFolder else { return }
        path.append(entry.url)
        load()
    }

    func goTo(index: Int) {
        guard index < path.count else { return }
        path = Array(path.prefix(index + 1))
        load()
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Analyze"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        path = [url]
        load()
    }
}

struct SpaceLensView: View {
    @StateObject private var lens = SpaceLensModel()
    @EnvironmentObject private var appModel: AppModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if lens.loading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("Measuring… \(lens.filesSeen.formatted()) files").monospacedDigit().foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if lens.denied {
                ContentUnavailableView("No access", systemImage: "lock",
                                       description: Text("macOS does not allow MacCleaner to read this folder."))
            } else if lens.entries.isEmpty && lens.pending.isEmpty {
                ContentUnavailableView("Empty folder", systemImage: "folder")
            } else {
                List {
                    ForEach(lens.entries) { entry in
                        LensRow(entry: entry, share: lens.total > 0 ? Double(entry.size) / Double(lens.total) : 0)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { lens.open(entry) }
                    }
                    ForEach(lens.pending, id: \.self) { url in
                        PendingLensRow(url: url, waitingForPermission: lens.waitsForPermission(url))
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .navigationTitle("Space Lens")
        .onAppear {
            if let request = appModel.spaceLensRequest {
                appModel.spaceLensRequest = nil
                lens.open(path: request)
            } else if lens.entries.isEmpty && !lens.loading {
                lens.load()
            }
        }
        .onChange(of: appModel.spaceLensRequest) { _, request in
            guard let request else { return }
            appModel.spaceLensRequest = nil
            lens.open(path: request)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "chart.pie")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 50)
                    .background(Color.purple.gradient, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Space Lens").font(.title2.weight(.semibold))
                    Text("See what takes up space. Double-click a folder to look inside. Space Lens only reads – it never deletes anything.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 4) {
                ForEach(Array(lens.path.enumerated()), id: \.offset) { index, url in
                    if index > 0 { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                    Button(index == 0 ? (url.path as NSString).abbreviatingWithTildeInPath : url.lastPathComponent) {
                        lens.goTo(index: index)
                    }
                    .buttonStyle(.link)
                    .disabled(index == lens.path.count - 1)
                }
                Spacer()
                if lens.measuring {
                    ProgressView().controlSize(.small)
                    Text("Measuring… \(lens.filesSeen.formatted()) files")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                } else if !lens.loading && !lens.entries.isEmpty {
                    Text(lens.total.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                Button { lens.load(refresh: true) } label: { Image(systemName: "arrow.clockwise") }
                    .help("Measure again")
                Button("Choose Folder…") { lens.chooseFolder() }
            }
        }
        .padding(20)
    }
}

struct PendingLensRow: View {
    let url: URL
    let waitingForPermission: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 22, height: 22)
                .opacity(0.6)
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                if waitingForPermission {
                    Label("Waiting for your permission – click “Allow” in the macOS dialog", systemImage: "hand.raised.fill")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    Text("Measuring…").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            ProgressView().controlSize(.small)
        }
        .padding(.vertical, 2)
    }
}

struct LensRow: View {
    let entry: SpaceLens.Entry
    let share: Double

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path))
                .resizable()
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).lineLimit(1).truncationMode(.middle)
                if let note = entry.note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                } else {
                    GeometryReader { geo in
                        Capsule().fill(Color.purple.gradient)
                            .frame(width: max(geo.size.width * share, 2))
                    }
                    .frame(height: 5)
                }
            }
            Text(entry.note == nil ? entry.size.formattedBytes : "–")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .trailing)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([entry.url])
            } label: {
                Image(systemName: "magnifyingglass.circle")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            Image(systemName: "chevron.right")
                .foregroundStyle(entry.isFolder ? Color.secondary : Color.clear)
        }
        .padding(.vertical, 2)
    }
}
