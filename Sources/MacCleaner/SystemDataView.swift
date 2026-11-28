import SwiftUI
import CleanerCore

@MainActor
final class SystemDataModel: ObservableObject {
    @Published var entries: [SystemDataEntry] = []
    @Published var loading = false
    @Published var filesSeen = 0
    @Published var measuredAt: Date?

    func measure() {
        guard !loading else { return }
        loading = true
        let counter = ScanCounter()
        let ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.filesSeen = counter.count }
        }
        Task {
            let result = await runBlocking { SystemDataReport.measure(counter: counter) }
            ticker.invalidate()
            entries = result
            loading = false
            measuredAt = Date()
        }
    }
}

struct SystemDataView: View {
    @EnvironmentObject var appModel: AppModel
    @StateObject private var model = SystemDataModel()

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "questionmark.folder")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 50, height: 50)
                        .background(Color.indigo.gradient, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("What is “System Data”?").font(.title2.weight(.semibold))
                        Text("Storage settings put everything that doesn't fit another category under System Data. Here is what it consists of on this Mac – and what you can do about each part. Measuring only reads; nothing is changed.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                HStack {
                    if model.loading {
                        ProgressView().controlSize(.small)
                        Text("Measuring… \(model.filesSeen.formatted()) files").monospacedDigit().foregroundStyle(.secondary)
                    } else if let date = model.measuredAt {
                        let total = model.entries.compactMap(\.size).reduce(0, +)
                        Text("These locations hold \(total.formattedBytes) (some overlap, and not all count as System Data) · measured \(date.formatted(date: .omitted, time: .shortened))")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { model.measure() } label: {
                        Label(model.measuredAt == nil ? "Measure" : "Measure Again", systemImage: "gauge.with.dots.needle.33percent")
                    }
                    .disabled(model.loading)
                }
                .font(.callout)
            }
            .padding(20)
            Divider()
            if model.entries.isEmpty {
                if model.loading {
                    ProgressView("Measuring…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("Not measured yet", systemImage: "gauge.with.dots.needle.33percent",
                                           description: Text("Click Measure to see what makes up System Data."))
                }
            } else {
                List(model.entries) { entry in
                    SystemDataRow(entry: entry) { open(entry.link) }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        }
        .navigationTitle("System Data")
        .onAppear { if model.entries.isEmpty { model.measure() } }
    }

    private func open(_ link: SystemDataLink?) {
        switch link {
        case .category(let id): appModel.pane = .category(id)
        case .spaceLens(let path):
            appModel.spaceLensRequest = path
            appModel.pane = .spaceLens
        case .uninstaller: appModel.pane = .uninstaller
        case .fullDiskAccess: appModel.openFullDiskAccessSettings()
        case nil: break
        }
    }
}

struct SystemDataRow: View {
    let entry: SystemDataEntry
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: entry.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.indigo)
                .frame(width: 28)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(entry.title).font(.headline)
                    Spacer()
                    Text(entry.size.map(\.formattedBytes) ?? "–")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(entry.size == nil ? .tertiary : .primary)
                }
                Text(entry.explanation).font(.callout).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline) {
                    Label(entry.advice, systemImage: "lightbulb").font(.callout)
                    Spacer()
                    if let title = linkTitle {
                        Button(title, action: action).controlSize(.small)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var linkTitle: String? {
        switch entry.link {
        case .category: return "Review"
        case .spaceLens: return "Open in Space Lens"
        case .uninstaller: return "Uninstaller"
        case .fullDiskAccess: return "Grant Access"
        case nil: return nil
        }
    }
}
