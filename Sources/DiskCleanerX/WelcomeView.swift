import SwiftUI

/// Shown once on first launch: what DiskCleanerX does, why it is safe, and the optional Full Disk Access step.
struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    let done: () -> Void

    private let points: [(String, Color, String, String)] = [
        ("shield.lefthalf.filled", .green, "Safe by design",
         "Only data your Mac can rebuild – caches, logs, build files. Your documents and system files are off-limits."),
        ("checklist", Brand.accent, "You decide",
         "Scanning only reads. Nothing is removed until you review it and confirm."),
        ("arrow.uturn.backward.circle.fill", .orange, "Undo anytime",
         "Everything goes to the Trash first, and History can put it back where it was."),
    ]

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .shadow(color: Brand.indigo.opacity(0.35), radius: 12, y: 4)
                Text("Welcome to DiskCleanerX").font(.heroTitle)
                Text("Free up disk space without worrying about what gets deleted.")
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 16) {
                ForEach(points, id: \.2) { symbol, color, title, text in
                    HStack(alignment: .top, spacing: 14) {
                        IconTile(symbol: symbol, color: color, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.headline)
                            Text(text).font(.callout).foregroundStyle(.secondary)
                                .lineLimit(3)
                                .frame(width: 404, alignment: .leading)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            NoticeCard(kind: .info, symbol: "lock.fill", title: "Optional: Full Disk Access",
                       message: "Lets DiskCleanerX include your Trash and measure Mail, Messages and iPhone backups. You can do this later.") {
                Button("Open Settings") { model.openFullDiskAccessSettings() }
            }
            Button("Get Started", action: done)
                .buttonStyle(.brand)
                .keyboardShortcut(.defaultAction)
        }
        .padding(32)
        .frame(width: 520)
    }
}
