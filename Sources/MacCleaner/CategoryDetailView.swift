import SwiftUI
import CleanerCore

struct CategoryDetailView: View {
    @EnvironmentObject var model: AppModel
    let category: CleanCategory
    @State private var showSkipped = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .navigationTitle(category.title)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: category.symbol)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 50)
                    .background(category.id.tint.gradient, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(category.title).font(.title2.weight(.semibold))
                    Text(category.summary).foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "checkmark.shield.fill").foregroundStyle(.green)
                Text(category.safetyNote).font(.callout)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

            if category.id == .toolCleanups {
                DockerNoticeBanner()
            }

            if model.results[category.id] != nil {
                HStack {
                    Group {
                        Button("Select All") { model.setCategory(category.id, selected: true) }
                        Button("Select None") { model.setCategory(category.id, selected: false) }
                    }
                    .disabled(model.items(category.id).isEmpty)
                    Spacer()
                    Text("\(model.selectedBytes(category.id).formattedBytes) of \(model.results[category.id]!.totalSize.formattedBytes) selected")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button { model.scan() } label: {
                        Label("Scan Again", systemImage: "magnifyingglass")
                    }
                    .disabled(model.isScanning)
                }
                .disabled(model.isCleaning)
            }
        }
        .padding(20)
    }

    @ViewBuilder
    private var content: some View {
        if let result = model.results[category.id] {
            if result.items.isEmpty && result.skipped.isEmpty {
                ContentUnavailableView {
                    Label(result.accessDenied ? "Access needed" : "Nothing to clean", systemImage: result.accessDenied ? "lock" : "checkmark.circle")
                } description: {
                    Text(result.accessDenied
                         ? "macOS did not allow MacCleaner to read this location. Grant Full Disk Access and scan again."
                         : result.notice == .dockerNotRunning
                         ? "Nothing else to clean right now. Open Docker Desktop above to include its cache."
                         : "This category is already clean.")
                } actions: {
                    if result.accessDenied {
                        Button("Open Privacy Settings") { model.openFullDiskAccessSettings() }
                    }
                }
            } else {
                List {
                    Section {
                        ForEach(result.items) { item in
                            ItemRow(item: item, isOn: model.binding(for: item))
                        }
                    }
                    let inUse = result.skipped.filter(\.inUse)
                    let protected = result.skipped.filter { !$0.inUse }
                    if !inUse.isEmpty {
                        Section {
                            ForEach(inUse) { InUseRow(item: $0, category: category.id) }
                        } header: {
                            HStack {
                                Label("In use right now – quit the app to include it", systemImage: "hourglass")
                                Spacer()
                                Text(model.inUseBytes(category.id).formattedBytes).monospacedDigit()
                            }
                            .foregroundStyle(.orange)
                        } footer: {
                            if let message = model.quitMessages[category.id] {
                                Text(message).foregroundStyle(.orange)
                            }
                        }
                    }
                    if !protected.isEmpty {
                        Section {
                            DisclosureGroup(isExpanded: $showSkipped) {
                                ForEach(protected) { SkippedRow(item: $0) }
                            } label: {
                                Label("\(protected.count) item\(protected.count == 1 ? "" : "s") protected",
                                      systemImage: "lock.shield")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .disabled(model.isCleaning)
            }
        } else if model.permissionWaitCategories.contains(category.id) {
            ContentUnavailableView {
                Label("Waiting for your permission", systemImage: "hand.raised.fill")
            } description: {
                Text("macOS is asking whether MacCleaner may read this folder. Look for the dialog and click “Allow”.")
            }
        } else if model.isScanning(category.id) {
            ProgressView("Scanning…").frame(maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("Not scanned yet", systemImage: "magnifyingglass")
            } description: {
                Text("Scan to see what can be removed here. Scanning never changes anything.")
            } actions: {
                Button("Scan Now") { model.scan() }.buttonStyle(.borderedProminent)
            }
        }
    }
}

struct ItemRow: View {
    let item: CleanItem
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.checkbox)
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(item.note ?? (item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption)
                    .foregroundStyle(item.note?.contains("not selected automatically") == true ? Color.orange : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text(item.size.formattedBytes)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            if item.action == nil {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                } label: {
                    Image(systemName: "magnifyingglass.circle")
                }
                .buttonStyle(.borderless)
                .help("Show in Finder")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { isOn.toggle() }
        .padding(.vertical, 2)
    }
}

/// Something MacCleaner could clean once the app using it is closed.
struct InUseRow: View {
    @EnvironmentObject var model: AppModel
    let item: SkippedItem
    let category: CategoryID

    var body: some View {
        let apps = model.quittableApps(item.blockingApps)
        HStack(spacing: 10) {
            Image(systemName: "hourglass").foregroundStyle(.orange).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(item.reason).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let size = item.size, size > 0 {
                Text(size.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            if model.quitting.contains(category) {
                ProgressView().controlSize(.small)
            } else if !apps.isEmpty {
                Button("Quit \(apps.compactMap(\.localizedName).joined(separator: ", "))") {
                    model.quitAndRescan(item.blockingApps, category: category)
                }
                .help("Asks the app to quit normally – it can still ask you to save – then scans again")
                .disabled(model.isScanning || model.isCleaning)
            }
        }
        .padding(.vertical, 2)
    }
}

struct SkippedRow: View {
    let item: SkippedItem

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(item.reason).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let size = item.size, size > 0 {
                Text(size.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }
}
