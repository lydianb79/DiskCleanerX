import SwiftUI
import CleanerCore

@MainActor
final class UninstallerModel: ObservableObject {
    @Published var apps: [InstalledApp] = []
    @Published var loadingApps = false
    @Published var selectedID: String?
    @Published var items: [CleanItem] = []
    @Published var selection: Set<String> = []
    @Published var loadingItems = false
    @Published var working = false
    @Published var message: String?
    @Published var search = ""

    var selectedApp: InstalledApp? { apps.first { $0.id == selectedID } }
    var filteredApps: [InstalledApp] {
        search.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }
    var selectedItems: [CleanItem] { items.filter { selection.contains($0.id) } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } }

    func isRunning(_ app: InstalledApp) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == app.bundleID }
    }

    func loadApps() {
        guard !loadingApps else { return }
        loadingApps = true
        Task {
            apps = await runBlocking { Uninstaller.installedApps() }
            loadingApps = false
            if let id = selectedID, !apps.contains(where: { $0.id == id }) { selectedID = nil; items = [] }
        }
    }

    func select(_ id: String?) {
        selectedID = id
        message = nil
        items = []
        selection = []
        guard let app = selectedApp else { return }
        loadingItems = true
        let others = apps
        let exclusions = UserDefaults.standard.stringArray(forKey: SettingsKey.exclusions) ?? []
        Task {
            let found = await runBlocking {
                let home = FileManager.default.homeDirectoryForCurrentUser
                return Uninstaller.relatedItems(for: app, otherApps: others, home: home,
                                                safety: SafetyGuard(home: home, exclusions: exclusions))
            }
            guard selectedID == app.id else { return }
            items = found
            selection = Set(found.filter(\.preselect).map(\.id))
            loadingItems = false
        }
    }

    func binding(for item: CleanItem) -> Binding<Bool> {
        Binding(get: { self.selection.contains(item.id) },
                set: { if $0 { self.selection.insert(item.id) } else { self.selection.remove(item.id) } })
    }

    func uninstall() {
        guard let app = selectedApp, !selectedItems.isEmpty else { return }
        working = true
        let chosen = selectedItems
        let exclusions = UserDefaults.standard.stringArray(forKey: SettingsKey.exclusions) ?? []
        Task {
            // Uninstall items are personal: the Cleaner always moves them to the Trash.
            let outcome = await runBlocking {
                Cleaner(exclusions: exclusions).clean(chosen, mode: .moveToTrash, running: RunningSoftware.current())
            }
            working = false
            if outcome.failures.isEmpty {
                message = "\(app.name) – \(outcome.trashedBytes.formattedBytes) moved to the Trash. You can put it back from History or the Trash."
            } else {
                message = "\(outcome.removedIDs.count) item(s) moved to the Trash, \(outcome.failures.count) left untouched: "
                    + outcome.failures.prefix(3).map { "\(URL(fileURLWithPath: $0.path).lastPathComponent) (\($0.reason))" }
                        .joined(separator: "; ")
            }
            items.removeAll { outcome.removedIDs.contains($0.id) }
            selection.subtract(outcome.removedIDs)
            loadApps()
        }
    }
}

struct UninstallerView: View {
    @StateObject private var model = UninstallerModel()
    @EnvironmentObject private var appModel: AppModel
    @State private var confirm = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                TextField("Search apps", text: $model.search)
                    .textFieldStyle(.roundedBorder)
                    .padding(10)
                List(selection: Binding(get: { model.selectedID }, set: { model.select($0) })) {
                    ForEach(model.filteredApps) { app in
                        HStack(spacing: 8) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                                .resizable().frame(width: 20, height: 20)
                            Text(app.name).lineLimit(1)
                        }
                        .tag(app.id)
                    }
                }
                .listStyle(.inset)
                .overlay { if model.loadingApps && model.apps.isEmpty { ProgressView() } }
            }
            .frame(width: 250)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .navigationTitle("Uninstaller")
        .onAppear { if model.apps.isEmpty { model.loadApps() } }
    }

    @ViewBuilder
    private var detail: some View {
        if let app = model.selectedApp {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                            .resizable().frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(app.name).font(.title2.weight(.semibold))
                            Text([app.version.map { "Version \($0)" }, app.bundleID].compactMap { $0 }.joined(separator: " · "))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "checkmark.shield.fill").foregroundStyle(.green)
                        Text("Only files with this app's exact identifier or name are listed. Data folders are not selected automatically. Everything goes to the Trash, so you can undo it.")
                            .font(.callout)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    if model.isRunning(app) {
                        Label("\(app.name) is running. Quit it before uninstalling.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    if let message = model.message {
                        Text(message).font(.callout).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("\(model.selectedBytes.formattedBytes) of \(model.totalBytes.formattedBytes) selected")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        Spacer()
                        Button(role: .destructive) { confirm = true } label: {
                            if model.working { ProgressView().controlSize(.small) } else {
                                Label("Uninstall…", systemImage: "trash")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.selectedItems.isEmpty || model.working || model.isRunning(app))
                    }
                }
                .padding(20)
                Divider()
                if model.loadingItems {
                    ProgressView("Looking for files…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(model.items) { item in
                        ItemRow(item: UninstallerView.labelled(item), isOn: model.binding(for: item))
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: true))
                }
            }
            .confirmationDialog("Move \(model.selectedItems.count) items of \(app.name) to the Trash?",
                                isPresented: $confirm) {
                Button("Move to Trash", role: .destructive) { model.uninstall() }
            } message: {
                Text("\(model.selectedBytes.formattedBytes) will be moved to the Trash. You can put items back from History until you empty the Trash.")
            }
        } else if let message = model.message {
            // The app was just uninstalled and has left the list – keep the confirmation visible.
            ContentUnavailableView {
                Label("Uninstalled", systemImage: "checkmark.circle.fill")
            } description: {
                Text(message)
            } actions: {
                Button("Show in History") { appModel.pane = .history }
            }
        } else {
            ContentUnavailableView {
                Label("Choose an app", systemImage: "xmark.app")
            } description: {
                Text("Pick an app on the left to see the app and the files it created – caches, settings, saved state and data folders such as downloaded AI models.")
            }
        }
    }

    /// Shows where each file lives next to what it is.
    static func labelled(_ item: CleanItem) -> CleanItem {
        let folder = (item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        return CleanItem(url: item.url, category: item.category, rootPath: item.rootPath, size: item.size,
                         lastModified: item.lastModified, note: "\(item.note ?? "") · \(folder)",
                         preselect: item.preselect, ownerBundleID: item.ownerBundleID)
    }
}
