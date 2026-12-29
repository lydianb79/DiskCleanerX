import SwiftUI
import UserNotifications
import CleanerCore

struct ConfirmCleanView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.removalMode) private var modeRaw = RemovalMode.moveToTrash.rawValue

    private var mode: RemovalMode { RemovalMode(rawValue: modeRaw) ?? .moveToTrash }

    var body: some View {
        let items = model.selectedItems
        let groups = Catalog.all.compactMap { category -> (CleanCategory, Int, Int64)? in
            let sel = items.filter { $0.category == category.id }
            return sel.isEmpty ? nil : (category, sel.count, sel.reduce(0) { $0 + $1.size })
        }
        let includesTrash = items.contains { Catalog.category($0.category).alwaysPermanent }
        let includesPersonal = items.contains { Catalog.category($0.category).personal || $0.category == .installers }
        let commands = items.compactMap(\.action)

        VStack(alignment: .leading, spacing: 18) {
            PageHeader(symbol: "sparkles", useBrandGradient: true,
                       title: "Clean \(model.selectedBytes.formattedBytes)?",
                       subtitle: "\(items.count) item\(items.count == 1 ? "" : "s") from \(groups.count) categor\(groups.count == 1 ? "y" : "ies")")

            VStack(spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element.0.id) { index, group in
                    let (category, count, bytes) = group
                    HStack(spacing: 10) {
                        IconTile(symbol: category.symbol, color: category.id.tint)
                        Text(category.title)
                        Text("\(count)").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(bytes.formattedBytes).monospacedDigit()
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                    if index < groups.count - 1 { Divider().padding(.leading, 44) }
                }
            }
            .card(padding: 4)

            Picker("Removal method", selection: $modeRaw) {
                ForEach(RemovalMode.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.radioGroup)

            VStack(alignment: .leading, spacing: 6) {
                if mode == .moveToTrash {
                    note("arrow.uturn.backward.circle", .blue,
                         "Items go to the Trash so you can restore them. The space is freed once you empty the Trash.")
                }
                if includesPersonal {
                    note("person.crop.circle.badge.exclamationmark", .orange,
                         "Your selection includes personal files. They are always moved to the Trash, never deleted directly.")
                }
                if includesTrash {
                    note("exclamationmark.triangle.fill", .orange, "Items already in the Trash are deleted permanently.")
                }
                if !commands.isEmpty {
                    note("terminal", .cyan,
                         "Will run: " + commands.map { "“\($0.commandLine)”" }.joined(separator: ", ") + ". These cannot be undone.")
                }
                note("checkmark.shield", .green,
                     "Every item is checked again right before removal. Anything that became in use is skipped.")
            }
            .font(.callout)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(mode == .moveToTrash ? "Move to Trash" : "Delete") {
                    dismiss()
                    model.clean()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.brandSmall)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func note(_ icon: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text)
        }
    }
}

struct ResultView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let outcome: CleanOutcome
    @State private var emptying = false
    @State private var emptied: (freed: Int64, failures: [CleanOutcome.Failure])?
    @State private var confirmEmpty = false
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: outcome.removedIDs.isEmpty ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 64, weight: .semibold))
                .foregroundStyle(outcome.removedIDs.isEmpty ? AnyShapeStyle(Color.orange) : AnyShapeStyle(Brand.gradient))
                .symbolEffect(.bounce, value: appeared)
                .shadow(color: Brand.indigo.opacity(outcome.removedIDs.isEmpty ? 0 : 0.35), radius: 14, y: 4)
                .onAppear { appeared = true }
                .accessibilityHidden(true)
            Text(outcome.removedIDs.isEmpty ? "Nothing was removed" : "All done")
                .font(.caption.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
            if outcome.deletedBytes > 0 {
                Text("\(outcome.deletedBytes.formattedBytes) freed").font(.heroTitle)
            }
            if let emptied {
                Text("\(emptied.freed.formattedBytes) deleted from the Trash")
                    .font(.title.weight(.bold))
                if !emptied.failures.isEmpty {
                    Text("\(emptied.failures.count) item(s) could not be deleted from the Trash.")
                        .foregroundStyle(.secondary)
                }
            } else if outcome.trashedBytes > 0 {
                Text("\(outcome.trashedBytes.formattedBytes) moved to the Trash")
                    .font(outcome.deletedBytes > 0 ? .title3 : .heroTitle)
                Text("The space is freed once these items are deleted from the Trash. You can still put them back from History until then.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                if !model.lastTrashed.isEmpty {
                    Button {
                        confirmEmpty = true
                    } label: {
                        if emptying { ProgressView().controlSize(.small) } else {
                            Label("Delete These \(model.lastTrashed.count) Items From the Trash", systemImage: "trash")
                        }
                    }
                    .disabled(emptying)
                    .confirmationDialog("Permanently delete the \(model.lastTrashed.count) items DiskCleanerX just moved to the Trash?",
                                        isPresented: $confirmEmpty) {
                        Button("Delete Permanently", role: .destructive) {
                            emptying = true
                            Task {
                                emptied = await model.emptyLastTrashed()
                                emptying = false
                            }
                        }
                    } message: {
                        Text("This frees \(outcome.trashedBytes.formattedBytes). Other items in your Trash are not touched. This cannot be undone.")
                    }
                }
            }
            if !outcome.failures.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(outcome.failures.count) item\(outcome.failures.count == 1 ? " was" : "s were") left untouched:")
                        .font(.headline)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(outcome.failures) { failure in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text((failure.path as NSString).abbreviatingWithTildeInPath)
                                        .lineLimit(1).truncationMode(.middle)
                                    Text(failure.reason).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
                }
                .padding(12)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
            }
            HStack {
                Button("History") { dismiss(); model.pane = .history }
                Spacer()
                Button("Scan Again") { dismiss(); model.scan() }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.brandSmall)
            }
        }
        .padding(28)
        .frame(width: 480)
    }
}

// MARK: Settings

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            ExclusionSettings().tabItem { Label("Exclusions", systemImage: "hand.raised") }
            MenuBarSettings().tabItem { Label("Menu Bar", systemImage: "menubar.rectangle") }
        }
        .frame(width: 520)
    }
}

struct GeneralSettings: View {
    @AppStorage(SettingsKey.removalMode) private var modeRaw = RemovalMode.moveToTrash.rawValue
    @AppStorage(SettingsKey.oldDownloadsDays) private var oldDays = 90
    @AppStorage(SettingsKey.recentHours) private var recentHours = 24
    @AppStorage(SettingsKey.largeFileMB) private var largeMB = 500
    @AppStorage("hideFullDiskAccessBanner") private var hideFullDiskAccessBanner = false

    var body: some View {
        Form {
            Picker("Removal method", selection: $modeRaw) {
                ForEach(RemovalMode.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Text("Personal files (Downloads, large files, duplicates) are always moved to the Trash.")
                .font(.caption).foregroundStyle(.secondary)
            Stepper(value: $oldDays, in: 30...730, step: 30) {
                LabeledContent("Old downloads", value: "unchanged for \(oldDays) days")
            }
            Stepper(value: $largeMB, in: 100...10_000, step: 100) {
                LabeledContent("Large files", value: "\(largeMB) MB or bigger")
            }
            Stepper(value: $recentHours, in: 1...168) {
                LabeledContent("Don't preselect caches used within", value: "\(recentHours) h")
            }
            Text("Changes apply to the next scan.").font(.caption).foregroundStyle(.secondary)
            Toggle("Remind me about Full Disk Access", isOn: Binding(get: { !hideFullDiskAccessBanner },
                                                                     set: { hideFullDiskAccessBanner = !$0 }))
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }
}

struct ExclusionSettings: View {
    @State private var paths: [String] = []
    @State private var selected: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("DiskCleanerX never removes these files or folders, anything inside them, or any folder that contains them.")
                .font(.callout).foregroundStyle(.secondary)
            List(selection: $selected) {
                ForEach(paths, id: \.self) { path in
                    Label((path as NSString).abbreviatingWithTildeInPath,
                          systemImage: FileManager.default.fileExists(atPath: path) ? "folder" : "questionmark.folder")
                        .tag(path)
                }
            }
            .frame(minHeight: 200)
            .overlay {
                if paths.isEmpty {
                    Text("No exclusions").foregroundStyle(.tertiary)
                }
            }
            HStack {
                Button { add() } label: { Image(systemName: "plus") }
                Button { remove() } label: { Image(systemName: "minus") }.disabled(selected == nil)
                Spacer()
            }
        }
        .padding(20)
        .onAppear { paths = UserDefaults.standard.stringArray(forKey: SettingsKey.exclusions) ?? [] }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches")
        panel.prompt = "Exclude"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !paths.contains(url.path) { paths.append(url.path) }
        save()
    }

    private func remove() {
        paths.removeAll { $0 == selected }
        selected = nil
        save()
    }

    private func save() {
        UserDefaults.standard.set(paths, forKey: SettingsKey.exclusions)
    }
}

struct MenuBarSettings: View {
    @AppStorage(SettingsKey.showMenuBar) private var showMenuBar = true
    @AppStorage(SettingsKey.notifyLowSpace) private var notify = false
    @AppStorage(SettingsKey.lowSpaceGB) private var lowSpaceGB = 20

    var body: some View {
        Form {
            Toggle("Show free space in the menu bar", isOn: $showMenuBar)
            Stepper(value: $lowSpaceGB, in: 5...500, step: 5) {
                LabeledContent("Warn when available space is below", value: "\(lowSpaceGB) GB")
            }
            Toggle("Send a notification when space is low", isOn: $notify)
                .onChange(of: notify) { _, on in
                    if on {
                        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                            if !granted { DispatchQueue.main.async { notify = false } }
                        }
                    }
                }
            Text("While the menu bar item is shown, DiskCleanerX keeps running after you close its window.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .padding(.vertical, 8)
    }
}
