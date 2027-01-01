import SwiftData
import SwiftUI

/// Every dictation kept on this device (F3): search, copy, favorite, delete.
struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TranscriptRecord.createdAt, order: .reverse) private var records: [TranscriptRecord]
    @State private var search = ""
    @State private var favoritesOnly = false
    @State private var confirmClear = false
    @State private var copiedID: String?

    private var filtered: [TranscriptRecord] {
        records.filter { record in
            (!favoritesOnly || record.isFavorite)
                && (search.isEmpty || record.text.localizedStandardContains(search))
        }
    }

    /// Records grouped by calendar day, newest first.
    private var sections: [(day: Date, items: [TranscriptRecord])] {
        let grouped = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.createdAt) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            List {
                if filtered.isEmpty {
                    ContentUnavailableView(
                        search.isEmpty ? L("履歴はまだありません") : L("見つかりません"),
                        systemImage: search.isEmpty ? "text.bubble" : "magnifyingglass",
                        description: Text(search.isEmpty ? InfoButton.oneSentencePerLine(L("キーボードで音声入力すると、ここに残ります。履歴はこの端末の中だけに保存されます。")) : L("「\(search)」を含む記録はありません。"))
                    )
                    .listRowBackground(Color.clear)
                }
                ForEach(sections, id: \.day) { section in
                    Section(section.day.formatted(.dateTime.year().month().day().weekday())) {
                        ForEach(section.items) { record in
                            NavigationLink {
                                TranscriptDetailView(record: record)
                            } label: {
                                TranscriptRow(record: record)
                            }
                            .swipeActions(edge: .leading) {
                                Button {
                                    UIPasteboard.general.string = record.text
                                    copiedID = record.sessionID
                                } label: {
                                    Label("コピー", systemImage: "doc.on.doc")
                                }
                                .tint(.blue)
                                Button {
                                    record.isFavorite.toggle()
                                } label: {
                                    Label(record.isFavorite ? L("お気に入り解除") : L("お気に入り"), systemImage: "star")
                                }
                                .tint(.yellow)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    context.delete(record)
                                } label: {
                                    Label("削除", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "履歴を検索")
            .navigationTitle("履歴")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Toggle(isOn: $favoritesOnly) {
                        Label("お気に入りのみ", systemImage: favoritesOnly ? "star.fill" : "star")
                    }
                    .toggleStyle(.button)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("すべて削除", systemImage: "trash", role: .destructive) { confirmClear = true }
                            .disabled(records.isEmpty)
                    } label: {
                        Label("その他", systemImage: "ellipsis")
                    }
                }
            }
            .confirmationDialog("履歴をすべて削除しますか？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("すべて削除", role: .destructive) {
                    try? context.delete(model: TranscriptRecord.self)
                    SystemLog.notice("history", L("履歴をすべて削除しました"))
                }
            } message: {
                Text("ダッシュボードの集計は残ります。")
            }
            .sensoryFeedback(.success, trigger: copiedID)
        }
    }
}

/// Full text, the raw recognizer output, and metrics for one dictation.
struct TranscriptDetailView: View {
    @Bindable var record: TranscriptRecord
    @State private var copied = false

    var body: some View {
        List {
            Section("入力した文章") {
                Text(record.text)
                    .textSelection(.enabled)
                Button(copied ? L("コピーしました") : L("コピー"), systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = record.text
                    copied = true
                }
                ShareLink(item: record.text)
            }
            if record.rawText != record.text {
                Section {
                    Text(record.rawText)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } header: {
                    InfoHeader(title: L("後処理の前"), info: L("フィラーの除去と置換辞書を適用する前の、モデルの出力です。"))
                }
            }
            Section("詳細") {
                LabeledContent("日時", value: record.createdAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("話した時間", value: record.audioSeconds.durationText)
                LabeledContent("認識にかかった時間", value: L("\(decimal(record.processingSeconds, 2)) 秒"))
                LabeledContent("速さ", value: L("\(decimal(record.speedFactor, 0)) 倍速"))
                LabeledContent("文字数", value: L("\(record.characterCount) 字"))
                LabeledContent("言語", value: record.language.title)
                LabeledContent("モデル", value: record.model.title)
            }
        }
        .navigationTitle("音声入力の記録")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button {
                record.isFavorite.toggle()
            } label: {
                Label("お気に入り", systemImage: record.isFavorite ? "star.fill" : "star")
            }
        }
        .sensoryFeedback(.success, trigger: copied)
    }
}
