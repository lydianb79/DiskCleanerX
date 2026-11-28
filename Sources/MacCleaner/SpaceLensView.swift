import SwiftUI
import CleanerCore

/// "Where did my disk space go?" browser. Reads everything; only your own files can be moved to the Trash.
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
    /// Entries that may be moved to the Trash (inside your personal folders, allowed by the safety guard).
    @Published var trashable: Set<String> = []
    @Published var message: String?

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
            await updateTrashable()
        }
    }

    func updateTrashable() async {
        let urls = entries.map(\.url)
        let exclusions = UserDefaults.standard.stringArray(forKey: SettingsKey.exclusions) ?? []
        trashable = await runBlocking {
            let guardian = SafetyGuard(home: FileManager.default.homeDirectoryForCurrentUser, exclusions: exclusions)
            return Set(urls.filter { guardian.validate($0, for: .spaceLens).isAllowed }.map(\.path))
        }
    }

    func canTrash(_ entry: SpaceLens.Entry) -> Bool { trashable.contains(entry.url.path) }

    /// Moves one of your own files or folders to the Trash (re-checked by the Cleaner, logged in History).
    func moveToTrash(_ entry: SpaceLens.Entry) {
        guard let root = SpaceLens.personalRoot(of: entry.url) else { return }
        let item = CleanItem(url: entry.url, category: .spaceLens, rootPath: root, size: entry.size,
                             lastModified: nil, note: nil, preselect: false)
        let exclusions = UserDefaults.standard.stringArray(forKey: SettingsKey.exclusions) ?? []
        Task {
            let outcome = await runBlocking {
                Cleaner(exclusions: exclusions).clean([item], mode: .moveToTrash, running: RunningSoftware.current())
            }
            if outcome.removedIDs.contains(item.id) {
                entries.removeAll { $0.url == entry.url }
                trashable.remove(entry.url.path)
                // Sizes of this folder and its parents changed – measure them again next time.
                cache = cache.filter { !entry.url.path.hasPrefix($0.key) }
                cache[current.path] = entries
                message = "“\(entry.name)” (\(entry.size.formattedBytes)) was moved to the Trash – you can put it back from History."
            } else {
                message = "“\(entry.name)” was left untouched: \(outcome.failures.first?.reason ?? "unknown reason")"
            }
        }
    }

    func open(path: String) {
        guard !path.isEmpty else { return }
        message = nil
        self.path = [URL(fileURLWithPath: path)]
        load()
    }

    func open(_ entry: SpaceLens.Entry) {
        guard entry.isFolder else { return }
        message = nil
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
    @AppStorage("spaceLensMode") private var mode = "list"
    @State private var pendingTrash: SpaceLens.Entry?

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
            } else if mode == "map" {
                TreemapView(entries: lens.entries, canTrash: lens.canTrash, open: lens.open,
                            trash: { pendingTrash = $0 })
                    .padding(12)
            } else {
                List {
                    ForEach(lens.entries) { entry in
                        LensRow(entry: entry, share: lens.total > 0 ? Double(entry.size) / Double(lens.total) : 0,
                                canTrash: lens.canTrash(entry), trash: { pendingTrash = entry })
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
        .confirmationDialog("Move “\(pendingTrash?.name ?? "")” to the Trash?",
                            isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } })) {
            Button("Move to Trash", role: .destructive) {
                if let entry = pendingTrash { lens.moveToTrash(entry) }
                pendingTrash = nil
            }
        } message: {
            Text("\(pendingTrash?.size.formattedBytes ?? "") will be moved to the Trash. You can put it back from History until you empty the Trash.")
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
                    Text("See what takes up space. Double-click a folder to look inside. Your own files in Desktop, Documents, Downloads, Movies, Music and Pictures can be moved to the Trash; everything else is read-only.")
                        .foregroundStyle(.secondary)
                    if let message = lens.message {
                        Text(message).font(.callout).foregroundStyle(.orange)
                    }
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
                Picker("View", selection: $mode) {
                    Image(systemName: "list.bullet").tag("list")
                    Image(systemName: "square.grid.2x2").tag("map")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 80)
                .help("List or map")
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
    var canTrash = false
    var trash: () -> Void = {}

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
            Button(action: trash) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Move to Trash")
                .opacity(canTrash ? 1 : 0)
                .disabled(!canTrash)
            Image(systemName: "chevron.right")
                .foregroundStyle(entry.isFolder ? Color.secondary : Color.clear)
        }
        .padding(.vertical, 2)
    }
}

/// Squarified treemap of a folder's contents: area = size. Double-click a folder to go inside.
struct TreemapView: View {
    let entries: [SpaceLens.Entry]
    let canTrash: (SpaceLens.Entry) -> Bool
    let open: (SpaceLens.Entry) -> Void
    let trash: (SpaceLens.Entry) -> Void

    private static let palette: [Color] = [.purple, .indigo, .blue, .teal, .cyan, .mint, .pink, .orange]

    var body: some View {
        GeometryReader { geo in
            let shown = Array(entries.filter { $0.size > 0 }.prefix(200))
            let rects = SpaceLens.treemap(shown.map { Double($0.size) },
                                          in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(shown, rects).enumerated()), id: \.element.0.id) { index, pair in
                    let (entry, rect) = pair
                    tile(entry, color: Self.palette[index % Self.palette.count], size: rect.size)
                        .frame(width: max(rect.width - 2, 0), height: max(rect.height - 2, 0))
                        .offset(x: rect.minX + 1, y: rect.minY + 1)
                }
            }
        }
    }

    private func tile(_ entry: SpaceLens.Entry, color: Color, size: CGSize) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(color.gradient.opacity(entry.isFolder ? 0.85 : 0.6))
            .overlay(alignment: .topLeading) {
                if size.width > 70 && size.height > 34 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.name).font(.caption.weight(.semibold)).lineLimit(1)
                        Text(entry.size.formattedBytes).font(.caption2.monospacedDigit())
                    }
                    .foregroundStyle(.white)
                    .padding(6)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { open(entry) }
            .help("\(entry.name) – \(entry.size.formattedBytes)")
            .contextMenu {
                if entry.isFolder { Button("Open") { open(entry) } }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
                if canTrash(entry) {
                    Divider()
                    Button("Move to Trash…", role: .destructive) { trash(entry) }
                }
            }
    }
}
