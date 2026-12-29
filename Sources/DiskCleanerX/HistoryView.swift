import SwiftUI
import CleanerCore

/// What can still be undone: items DiskCleanerX moved to the Trash that are still there.
/// Once the Trash is emptied they are gone for good, so they are no longer listed
/// (the complete record stays in the log file).
struct HistoryView: View {
    @State private var sessions: [RestorableSession] = []
    @State private var message: String?
    @State private var loaded = false

    struct RestorableSession: Identifiable {
        let id: UUID
        let date: Date
        let entries: [HistoryEntry]
        var bytes: Int64 { entries.reduce(0) { $0 + $1.size } }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                PageHeader(symbol: "arrow.uturn.backward", color: .blue, title: "History",
                           subtitle: "Items DiskCleanerX moved to the Trash can be put back where they were – until the Trash is emptied.") {
                    Button("Show Log File") {
                        NSWorkspace.shared.activateFileViewerSelecting([HistoryStore().url])
                    }
                    .help("The complete record of everything DiskCleanerX has done")
                }
                if let message {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, Metrics.page)
            .padding(.vertical, 20)
            Divider()
            if !loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if sessions.isEmpty {
                ContentUnavailableView {
                    Label("Nothing to put back", systemImage: "checkmark.circle")
                } description: {
                    Text("Items DiskCleanerX moves to the Trash appear here until the Trash is emptied. After that they are gone for good – the log file still records what was removed.")
                }
            } else {
                List {
                    ForEach(sessions) { session in
                        Section {
                            ForEach(session.entries) { entry in
                                HistoryRow(entry: entry) { putBack([entry]) }
                            }
                        } header: {
                            HStack {
                                Text(session.date.formatted(date: .abbreviated, time: .shortened))
                                Text("· \(session.entries.count) item\(session.entries.count == 1 ? "" : "s") · \(session.bytes.formattedBytes)")
                                    .monospacedDigit()
                                Spacer()
                                if session.entries.count > 1 {
                                    Button("Put Back All") { putBack(session.entries) }
                                        .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("History")
        .onAppear(perform: reload)
    }

    private func reload() {
        let fm = FileManager.default
        sessions = HistoryStore().load().compactMap { session in
            let restorable = session.entries.filter {
                $0.action == .trashed && HistoryStore.existsInTrash($0) && !fm.fileExists(atPath: $0.path)
            }
            return restorable.isEmpty ? nil : RestorableSession(id: session.id, date: session.date, entries: restorable)
        }
        loaded = true
    }

    private func putBack(_ entries: [HistoryEntry]) {
        var restored: [HistoryEntry] = []
        var failures: [String] = []
        for entry in entries {
            switch HistoryStore.putBack(entry) {
            case .success: restored.append(entry)
            case .failure(let error): failures.append("“\(entry.name)”: \(error.localizedDescription)")
            }
        }
        if !restored.isEmpty {
            HistoryStore().append(HistorySession(date: Date(), mode: "restore", entries: restored.map {
                HistoryEntry(path: $0.path, name: $0.name, size: $0.size, action: .restored,
                             trashPath: nil, detail: "Put back from the Trash")
            }))
        }
        if failures.isEmpty {
            message = restored.count == 1 ? "“\(restored[0].name)” was put back."
                                          : "\(restored.count) items were put back."
        } else {
            message = "Could not put back " + failures.joined(separator: "; ")
        }
        reload()
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry
    let putBack: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.trashPath ?? entry.path))
                .resizable()
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name).lineLimit(1).truncationMode(.middle)
                Text("From " + ((entry.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if entry.size > 0 {
                Text(entry.size.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Button("Put Back", action: putBack)
                .help("Move the item from the Trash back to its original place")
                .accessibilityLabel("Put back \(entry.name)")
        }
        .padding(.vertical, 2)
    }
}
