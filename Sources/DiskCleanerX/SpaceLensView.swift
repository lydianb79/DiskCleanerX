import SwiftUI
import CleanerCore

/// Read-only "where did my disk space go?" browser.
///
/// Every folder gets its own measurement, which keeps running while you look inside a subfolder. Going back up
/// shows that folder's finished (or still running) result at once instead of starting over.
@MainActor
final class SpaceLensModel: ObservableObject {
    /// One folder's measurement.
    final class Job {
        let folder: URL
        var entries: [SpaceLens.Entry] = []
        /// Items still being measured; shown as rows so one slow or blocked folder never hides the rest.
        var pending: [URL] = []
        var loading = true
        var denied = false
        var done = false
        let counter = ScanCounter()
        let startedAt = Date()
        var task: Task<Void, Never>?

        init(folder: URL) { self.folder = folder }
    }

    @Published private(set) var path: [URL] = [FileManager.default.homeDirectoryForCurrentUser]
    /// Bumped whenever the current folder's job changes, so the view redraws.
    @Published private var revision = 0
    @Published var now = Date()

    private var jobs: [String: Job] = [:]
    private var ticker: Timer?

    var current: URL { path.last! }
    private var job: Job? { jobs[current.path] }
    var entries: [SpaceLens.Entry] { job?.entries ?? [] }
    var pending: [URL] { job?.pending ?? [] }
    var loading: Bool { job?.loading ?? true }
    var denied: Bool { job?.denied ?? false }
    var filesSeen: Int { job?.counter.count ?? 0 }
    var total: Int64 { entries.reduce(0) { $0 + $1.size } }
    var measuring: Bool { !pending.isEmpty }
    var canGoUp: Bool { path.count > 1 || current.path != "/" }

    /// True when a folder has been waiting long enough that macOS is probably showing a permission dialog.
    func waitsForPermission(_ url: URL) -> Bool {
        guard let job else { return false }
        return SpaceLens.asksPermission(url) && now.timeIntervalSince(job.startedAt) > 3
    }

    /// Shows the current folder: its existing measurement if there is one, otherwise a new one.
    func load(refresh: Bool = false) {
        let folder = current
        if refresh, let old = jobs[folder.path] {
            old.task?.cancel()
            jobs[folder.path] = nil
        }
        // Folders you left sideways won't be needed soon – stop their unfinished measurements.
        let keep = Set(path.map(\.path))
        for (key, other) in jobs where !keep.contains(key) && !other.done {
            other.task?.cancel()
            jobs[key] = nil
        }
        if jobs[folder.path] == nil { start(folder) }
        changed()
    }

    private func start(_ folder: URL) {
        let job = Job(folder: folder)
        jobs[folder.path] = job
        startTicker()
        job.task = Task { [weak self] in
            let urls = await runBlocking { SpaceLens.list(folder) }
            guard let self, !Task.isCancelled else { return }
            guard let urls else {
                job.denied = true
                job.loading = false
                job.done = true
                self.changed(job)
                return
            }
            let skipped = await runBlocking { SpaceLens.skippedFolders() }
            job.pending = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            job.loading = false
            self.changed(job)
            let counter = job.counter
            await withTaskGroup(of: SpaceLens.Entry.self) { group in
                for url in urls {
                    group.addTask { await runBlocking { SpaceLens.measure(url, skipped: skipped, counter: counter) } }
                }
                for await entry in group {
                    guard !Task.isCancelled else { break }
                    job.entries.append(entry)
                    job.entries.sort { $0.size > $1.size }
                    job.pending.removeAll { $0 == entry.url }
                    self.changed(job)
                }
            }
            guard !Task.isCancelled else { return }
            job.done = true
            self.changed(job)
        }
    }

    /// Redraws if `job` is the folder on screen (or always, without a job).
    private func changed(_ job: Job? = nil) {
        if job == nil || job === self.job { revision &+= 1 }
    }

    /// Updates the file counter and permission hints while anything is measured.
    private func startTicker() {
        guard ticker == nil else { return }
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.now = Date()
                if self.jobs.values.allSatisfy(\.done) {
                    self.ticker?.invalidate()
                    self.ticker = nil
                }
            }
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

    /// One level up – also above the folder you started in.
    func goUp() {
        if path.count > 1 {
            goTo(index: path.count - 2)
        } else if current.path != "/" {
            path = [current.deletingLastPathComponent()]
            load()
        }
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
                                       description: Text("macOS does not allow DiskCleanerX to read this folder."))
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
                .id(lens.current)   // each folder starts at the top
            }
        }
        .navigationTitle("Space Lens")
        .onAppear {
            if let request = appModel.spaceLensRequest {
                appModel.spaceLensRequest = nil
                lens.open(path: request)
            } else {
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
            PageHeader(symbol: "chart.pie.fill", color: .purple, title: "Space Lens",
                       subtitle: "See what takes up space. Double-click a folder to look inside. Space Lens only reads – it never deletes anything.")
            HStack(spacing: 4) {
                Button { lens.goUp() } label: { Image(systemName: "chevron.up") }
                    .help("Enclosing folder")
                    .disabled(!lens.canGoUp)
                    .padding(.trailing, 4)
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
