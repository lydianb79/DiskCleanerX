import SwiftUI
import CleanerCore

struct CategoryDetailView: View {
    @EnvironmentObject var model: AppModel
    let category: CleanCategory
    @State private var showSkipped = false
    @State private var sortOrder = [KeyPathComparator(\CleanItem.size, order: .reverse)]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            if let result = model.results[category.id], !result.items.isEmpty {
                bottomBar
            }
        }
        .navigationTitle(category.title)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(symbol: category.symbol, color: category.id.tint, title: category.title,
                       subtitle: category.summary) {
                if model.results[category.id] != nil {
                    Button { model.scan() } label: { Label("Scan Again", systemImage: "arrow.clockwise") }
                        .disabled(model.isScanning || model.isCleaning)
                }
            }
            SafetyNote(text: category.safetyNote)
            if category.id == .toolCleanups {
                DockerNoticeBanner()
            }
        }
        .padding(.horizontal, Metrics.page)
        .padding(.vertical, 20)
    }

    /// Says what was actually checked, so an empty result is never mistaken for a skipped one.
    static func emptyExplanation(_ result: CategoryResult) -> String {
        /// "~/Library/Developer/Xcode" + ["iOS DeviceSupport", …] when all folders share a parent.
        func grouped(_ folders: [String]) -> (parent: String?, names: String) {
            let parents = Set(folders.map { ($0 as NSString).deletingLastPathComponent })
            let shown = folders.count > 1 && parents.count == 1
                ? folders.map { ($0 as NSString).lastPathComponent } : folders.map { "~/" + $0 }
            let names = shown.count <= 2 ? shown.joined(separator: " and ")
                : shown.dropLast().joined(separator: ", ") + " and " + shown.last!
            return (folders.count > 1 && parents.count == 1 ? "~/" + parents.first! : nil, names)
        }
        var text: String
        if !result.checkedFolders.isEmpty {
            let g = grouped(result.checkedFolders)
            text = g.parent.map { "Checked \(g.names) in \($0) – nothing there can be removed." }
                ?? "Checked \(g.names) – nothing there can be removed."
        } else if !result.missingFolders.isEmpty {
            let g = grouped(result.missingFolders)
            text = g.parent.map { "\($0) has no \(g.names) folders, so there is nothing to clean." }
                ?? "\(g.names) \(result.missingFolders.count == 1 ? "doesn't" : "don't") exist on this Mac, so there is nothing to clean."
        } else {
            text = "This category is already clean."
        }
        if let blocker = result.blockedBy {
            text += " \(blocker), so anything that appears here is left alone until you quit it."
        }
        return text
    }

    // MARK: Table

    @ViewBuilder
    private var content: some View {
        if let result = model.results[category.id] {
            if result.items.isEmpty && result.skipped.isEmpty {
                ContentUnavailableView {
                    Label(result.accessDenied ? "Access needed" : "Nothing to clean",
                          systemImage: result.accessDenied ? "lock" : "checkmark.circle")
                } description: {
                    Text(result.accessDenied
                         ? "macOS did not allow DiskCleanerX to read this location. Grant Full Disk Access and scan again."
                         : result.notice == .dockerNotRunning
                         ? "Nothing else to clean right now. Open Docker Desktop above to include its cache."
                         : Self.emptyExplanation(result))
                } actions: {
                    if result.accessDenied {
                        Button("Open Privacy Settings") { model.openFullDiskAccessSettings() }
                    }
                }
            } else {
                VStack(spacing: 0) {
                    if !result.items.isEmpty {
                        itemsTable(result.items)
                    }
                    skippedPanel(result)
                }
                .disabled(model.isCleaning)
            }
        } else if model.permissionWaitCategories.contains(category.id) {
            ContentUnavailableView {
                Label("Waiting for your permission", systemImage: "hand.raised.fill")
            } description: {
                Text("macOS is asking whether DiskCleanerX may read this folder. Look for the dialog and click “Allow”.")
            }
        } else if model.isScanning(category.id) {
            ProgressView("Scanning…").frame(maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label("Not scanned yet", systemImage: "magnifyingglass")
            } description: {
                Text("Scan to see what can be removed here. Scanning never changes anything.")
            } actions: {
                Button("Scan Now") { model.scan() }.buttonStyle(.brandSmall)
            }
        }
    }

    private func itemsTable(_ items: [CleanItem]) -> some View {
        Table(items.sorted(using: sortOrder), sortOrder: $sortOrder) {
            TableColumn("") { item in
                Toggle("", isOn: model.binding(for: item))
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .accessibilityLabel("Select \(item.name)")
            }
            .width(22)
            TableColumn("Name", value: \.name) { item in
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                        .resizable()
                        .frame(width: 18, height: 18)
                        .accessibilityHidden(true)
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                }
                .help(item.url.path)
            }
            .width(min: 140, ideal: 190, max: 320)
            TableColumn("Details", value: \.detailText) { item in
                Text(item.detailText)
                    .foregroundStyle(item.note?.contains("not selected automatically") == true ? Color.orange : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(item.detailText)
            }
            .width(min: 120)
            TableColumn("Size", value: \.size) { item in
                Text(item.size.formattedBytes)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(78)
            TableColumn("Last Changed", value: \.sortDate) { item in
                Text(item.lastModified.map {
                    $0.formatted(Date.RelativeFormatStyle(presentation: .named).locale(Locale(identifier: "en_US")))
                } ?? "–")
                    .foregroundStyle(.secondary)
            }
            .width(104)
            TableColumn("") { item in
                if item.action == nil {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([item.url])
                    } label: {
                        Image(systemName: "arrow.right.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Show in Finder")
                    .accessibilityLabel("Show \(item.name) in Finder")
                }
            }
            .width(22)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
    }

    // MARK: In use / protected

    @ViewBuilder
    private func skippedPanel(_ result: CategoryResult) -> some View {
        let inUse = result.skipped.filter(\.inUse)
        let protected = result.skipped.filter { !$0.inUse && !$0.needsAdmin }
        let adminOnly = result.skipped.filter(\.needsAdmin)
        if !inUse.isEmpty || !protected.isEmpty || !adminOnly.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !inUse.isEmpty {
                        HStack {
                            Label("In use right now – quit the app to include it", systemImage: "hourglass")
                            Spacer()
                            SizeBadge(text: model.inUseBytes(category.id).formattedBytes)
                        }
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.orange)
                        ForEach(inUse) { InUseRow(item: $0, category: category.id) }
                        if let message = model.quitMessages[category.id] {
                            Text(message).font(.caption).foregroundStyle(.orange)
                        }
                    }
                    if !adminOnly.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Left behind in /Library – needs an administrator", systemImage: "person.badge.key")
                                .font(.callout.weight(.semibold))
                            Text("DiskCleanerX never changes files outside your home folder. Move these to the Trash in Finder (you will be asked for your password), then restart your Mac.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(adminOnly) { AdminItemRow(item: $0) }
                    }
                    if !protected.isEmpty {
                        DisclosureGroup(isExpanded: $showSkipped) {
                            VStack(spacing: 6) { ForEach(protected) { SkippedRow(item: $0) } }
                                .padding(.top, 6)
                        } label: {
                            Label("\(protected.count) item\(protected.count == 1 ? "" : "s") protected",
                                  systemImage: "lock.shield")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, Metrics.page)
                .padding(.vertical, 12)
            }
            .frame(maxHeight: result.items.isEmpty ? .infinity : (showSkipped ? 260 : 150))
            .background(.background.secondary)
            .overlay(alignment: .top) { Divider() }
        }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        let items = model.items(category.id)
        let selectedHere = items.filter { model.selection.contains($0.id) }
        return HStack(spacing: 12) {
            Menu {
                Button("Select All") { model.setCategory(category.id, selected: true) }
                Button("Select None") { model.setCategory(category.id, selected: false) }
            } label: {
                Text("\(selectedHere.count) of \(items.count) selected")
            }
            .menuStyle(.borderlessButton)
            .frame(width: 150, alignment: .leading)
            SizeBadge(text: model.selectedBytes(category.id).formattedBytes, highlighted: !selectedHere.isEmpty)
            Spacer()
            if model.selectedBytes > model.selectedBytes(category.id) {
                Text("\(model.selectedBytes.formattedBytes) selected in total")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button {
                model.showConfirm = true
            } label: {
                Label("Review & Clean \(model.selectedBytes.formattedBytes)", systemImage: "sparkles")
            }
            .buttonStyle(.brandSmall)
            .disabled(model.selection.isEmpty || model.isScanning || model.isCleaning)
        }
        .padding(.horizontal, Metrics.page)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

extension CleanItem {
    var detailText: String {
        note ?? (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    var sortDate: Date { lastModified ?? .distantPast }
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

/// Something DiskCleanerX could clean once the app using it is closed.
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

struct AdminItemRow: View {
    let item: SkippedItem

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.url.pathExtension == "plist" ? "gearshape.2" : "terminal")
                .foregroundStyle(.secondary).frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.url.path).lineLimit(1).truncationMode(.middle)
                Text(item.reason).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            .accessibilityLabel("Show \(item.name) in Finder")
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
