import SwiftUI
import CleanerCore

struct HistoryView: View {
    @State private var sessions: [HistorySession] = []
    @State private var message: String?
    @State private var refresh = 0

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 50, height: 50)
                        .background(Color.blue.gradient, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("History").font(.title2.weight(.semibold))
                        Text("Everything MacCleaner has removed. Items that are still in the Trash can be put back where they were.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Show Log File") {
                        NSWorkspace.shared.activateFileViewerSelecting([HistoryStore().url])
                    }
                }
                if let message {
                    Text(message).font(.callout).foregroundStyle(.orange)
                }
            }
            .padding(20)
            Divider()
            if sessions.isEmpty {
                ContentUnavailableView("No cleanups yet", systemImage: "clock",
                                       description: Text("Cleanups you run will be listed here."))
            } else {
                List {
                    ForEach(sessions) { session in
                        Section {
                            ForEach(session.entries) { entry in
                                HistoryRow(entry: entry, refresh: refresh) { putBack(entry) }
                            }
                        } header: {
                            HStack {
                                Text(session.date.formatted(date: .abbreviated, time: .shortened))
                                Spacer()
                                Text("\(session.entries.count) items · \(session.removedBytes.formattedBytes)")
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("History")
        .onAppear { sessions = HistoryStore().load() }
    }

    private func putBack(_ entry: HistoryEntry) {
        switch HistoryStore.putBack(entry) {
        case .success:
            message = "“\(entry.name)” was put back."
            HistoryStore().append(HistorySession(date: Date(), mode: "restore", entries: [
                HistoryEntry(path: entry.path, name: entry.name, size: entry.size, action: .restored,
                             trashPath: nil, detail: "Put back from the Trash"),
            ]))
            sessions = HistoryStore().load()
        case .failure(let error):
            message = "Could not put back “\(entry.name)”: \(error.localizedDescription)"
        }
        refresh += 1
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry
    let refresh: Int
    let putBack: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name).lineLimit(1).truncationMode(.middle)
                Text(entry.detail ?? (entry.path as NSString).abbreviatingWithTildeInPath)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if entry.size > 0 {
                Text(entry.size.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            if entry.action == .trashed {
                let _ = refresh
                Button("Put Back", action: putBack)
                    .disabled(!HistoryStore.existsInTrash(entry) || FileManager.default.fileExists(atPath: entry.path))
                    .help("Move the item from the Trash back to its original place")
            }
        }
        .padding(.vertical, 2)
    }

    private var icon: String {
        switch entry.action {
        case .trashed: return "trash"
        case .deleted: return "xmark.bin"
        case .command: return "terminal"
        case .skipped: return "lock.shield"
        case .failed: return "exclamationmark.triangle"
        case .restored: return "arrow.uturn.backward"
        }
    }

    private var color: Color {
        switch entry.action {
        case .trashed, .restored: return .blue
        case .deleted, .command: return .green
        case .skipped: return .secondary
        case .failed: return .orange
        }
    }
}
