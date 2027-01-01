import SwiftUI

/// The persistent system log shared by the app and the keyboard.
struct LogView: View {
    @State private var entries: [SystemLog.Entry] = []
    @State private var minimumLevel: SystemLog.Level = .info
    @State private var source: SystemLog.Source?
    @State private var confirmClear = false
    @State private var exportText = ""
    @State private var revision: [Int] = []

    private var filtered: [SystemLog.Entry] {
        entries.filter { $0.level >= minimumLevel && (source == nil || $0.source == source) }
    }

    var body: some View {
        List {
            Section {
                Picker("重要度", selection: $minimumLevel) {
                    Text("すべて").tag(SystemLog.Level.debug)
                    Text("情報以上").tag(SystemLog.Level.info)
                    Text("注意以上").tag(SystemLog.Level.notice)
                    Text("エラーのみ").tag(SystemLog.Level.error)
                }
                Picker("記録元", selection: $source) {
                    Text("すべて").tag(SystemLog.Source?.none)
                    Text("アプリ").tag(SystemLog.Source?.some(.app))
                    Text("キーボード").tag(SystemLog.Source?.some(.keyboard))
                    Text("AU").tag(SystemLog.Source?.some(.audioUnit))
                }
            }
            Section("\(filtered.count) 件") {
                if filtered.isEmpty {
                    Text("記録はありません。")
                        .foregroundStyle(.secondary)
                }
                ForEach(filtered) { entry in
                    LogRow(entry: entry)
                }
            }
        }
        .navigationTitle("システムログ")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: exportText, preview: SharePreview("システムログ")) {
                    Label("書き出す", systemImage: "square.and.arrow.up")
                }
                Button("消去", systemImage: "trash", role: .destructive) { confirmClear = true }
            }
        }
        .confirmationDialog("ログを消去しますか？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("消去", role: .destructive) {
                SystemLog.clear()
                reload(force: true)
            }
        }
        .refreshable { reload(force: true) }
        .task {
            // Keeps the list live while it is open; the files are only parsed when they changed.
            while !Task.isCancelled {
                reload()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func reload(force: Bool = false) {
        let current = SystemLog.revision()
        guard force || current != revision else { return }
        revision = current
        entries = SystemLog.entries()
        exportText = SystemLog.exportText(entries)
    }
}

private struct LogRow: View {
    let entry: SystemLog.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .foregroundStyle(color)
                Text(entry.level.rawValue.uppercased())
                    .font(.caption2.monospaced().weight(.bold))
                    .foregroundStyle(color)
                Text(verbatim: "\(entry.source == .app ? L("アプリ") : entry.source == .keyboard ? L("キーボード") : "AU") / \(entry.category)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(entry.date.formatted(.dateTime.month().day().hour().minute().second()))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(entry.message)
                .font(.footnote)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch entry.level {
        case .debug: .gray
        case .info: .blue
        case .notice: .teal
        case .error: .orange
        case .fault: .red
        }
    }

    private var symbol: String {
        switch entry.level {
        case .debug: "ant"
        case .info: "info.circle"
        case .notice: "bell"
        case .error: "exclamationmark.triangle.fill"
        case .fault: "xmark.octagon.fill"
        }
    }
}
