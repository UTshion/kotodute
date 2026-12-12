import AVFAudio
import Charts
import SwiftData
import SwiftUI

/// Usage at a glance: headline numbers, daily activity, system health and recent dictations.
struct DashboardView: View {
    @Environment(DictationService.self) private var service
    @Query(sort: \TranscriptRecord.createdAt, order: .reverse) private var records: [TranscriptRecord]
    @State private var keyboardStatus = DictationChannel.readKeyboardStatus()
    @State private var micPermission = AVAudioApplication.shared.recordPermission
    @State private var selectedDay: Date?
    @State private var draft = ""
    @FocusState private var draftFocused: Bool

    private var stats: DashboardStats { DashboardStats(records: records) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    hero
                    statGrid
                    activityChart
                    systemCard
                    tryItCard
                    recentCard
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AmbientBackground())
            .navigationTitle("音声入力")
            .refreshable { refresh() }
            .onAppear { refresh() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                refresh()
            }
        }
    }

    private func refresh() {
        keyboardStatus = DictationChannel.readKeyboardStatus()
        micPermission = AVAudioApplication.shared.recordPermission
    }

    // MARK: Hero

    private var hero: some View {
        let stats = stats
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                activityBadge
                Spacer()
                Text(service.currentModel.title)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassEffect()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("節約できた時間")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(stats.savedSeconds.durationText)
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                    .foregroundStyle(LinearGradient(colors: [Palette.accent, Palette.accentSoft], startPoint: .leading, endPoint: .trailing))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text("手入力（毎分 \(Int(DashboardStats.japaneseCharactersPerMinute)) 文字）と比べた推定です。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(Palette.accent.opacity(0.08)), in: .rect(cornerRadius: 28))
        .padding(.top, 4)
    }

    private var activityBadge: some View {
        let (text, symbol, color): (String, String, Color) = switch service.activity {
        case .idle where service.keepAlive.isActive && service.modelLoaded: ("待機中", "checkmark.circle.fill", .green)
        case .idle where !service.keepAlive.isActive: ("常駐が停止", "pause.circle.fill", .orange)
        case .idle: ("モデル未準備", "exclamationmark.circle.fill", .orange)
        case .loadingModel: ("モデルを読み込み中", "arrow.triangle.2.circlepath", .blue)
        case .listening: ("聞き取り中", "waveform", .red)
        case .transcribing: ("文字にしています", "text.bubble.fill", .blue)
        }
        return Label(text, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .symbolEffect(.variableColor.iterative, isActive: service.activity == .listening)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassEffect()
            .accessibilityIdentifier("serviceActivity")
    }

    // MARK: Stats

    private var statGrid: some View {
        let stats = stats
        return Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                StatTile(title: "入力した文字", value: stats.totalCharacters.grouped, unit: "字",
                         caption: "今日 \(stats.todayCharacters.grouped) 字", symbol: "character.cursor.ibeam")
                StatTile(title: "音声入力の回数", value: stats.totalSessions.grouped, unit: "回",
                         caption: stats.streakDays > 0 ? "\(stats.streakDays) 日連続" : "今日はまだです", symbol: "mic.fill")
            }
            GridRow {
                StatTile(title: "話した時間", value: stats.totalAudioSeconds.durationText,
                         caption: "録音の合計", symbol: "waveform")
                StatTile(title: "認識の速さ", value: stats.averageSpeedFactor > 0 ? String(format: "%.0f", stats.averageSpeedFactor) : "–",
                         unit: stats.averageSpeedFactor > 0 ? "倍速" : nil,
                         caption: stats.averageLatency > 0 ? String(format: "平均 %.1f 秒で完了", stats.averageLatency) : "記録がまだありません",
                         symbol: "bolt.fill")
            }
        }
    }

    // MARK: Chart

    private var activityChart: some View {
        let days = stats.days
        let selected = selectedDay.flatMap { day in days.first { Calendar.current.isDate($0.date, inSameDayAs: day) } }
        return Card {
            CardHeader(title: "直近 14 日の入力", symbol: "chart.bar.fill",
                       trailing: selected.map { "\($0.date.formatted(.dateTime.month().day())) ・ \($0.characters.grouped) 字 ・ \($0.sessions) 回" })
            Chart(days) { day in
                BarMark(
                    x: .value("日付", day.date, unit: .day),
                    y: .value("文字数", day.characters),
                    width: .ratio(0.6)
                )
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                .foregroundStyle(Palette.accent.opacity(selected == nil || selected?.date == day.date ? 1 : 0.35))
                if let selected, selected.date == day.date {
                    RuleMark(x: .value("日付", day.date, unit: .day))
                        .foregroundStyle(.secondary.opacity(0.3))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .zIndex(-1)
                }
            }
            .chartXSelection(value: $selectedDay)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 3)) { _ in
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day(), centered: true)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.secondary.opacity(0.25))
                    AxisValueLabel()
                }
            }
            .frame(height: 170)
            .accessibilityLabel("直近14日の入力文字数")
            if days.allSatisfy({ $0.characters == 0 }) {
                Text("キーボードで音声入力すると、ここに日ごとの文字数が出ます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: System

    private var systemCard: some View {
        Card {
            CardHeader(title: "システムの状態", symbol: "gauge.with.dots.needle.67percent")
            StatusRow(
                title: "バックグラウンド常駐",
                detail: service.keepAlive.isActive
                    ? "ほかのアプリのキーボードから文字にできます。"
                    : "止まっています。アプリを開き直すと再開します。",
                state: service.keepAlive.isActive ? .good : .warning)
            modelRow
            StatusRow(
                title: "キーボード",
                detail: keyboardDetail,
                state: keyboardStatus?.hasFullAccess == true ? .good : .warning)
            StatusRow(
                title: "マイク",
                detail: micDetail,
                state: micPermission == .granted ? .good : (micPermission == .denied ? .bad : .warning))
            if micPermission == .undetermined {
                Button("マイクの使用を許可する") {
                    AVAudioApplication.requestRecordPermission { granted in
                        Task { @MainActor in micPermission = granted ? .granted : .denied }
                    }
                }
                .buttonStyle(.glassProminent)
            }
            if let error = service.lastError {
                StatusRow(title: "直近のエラー", detail: error, state: .bad)
            }
        }
    }

    private var modelRow: some View {
        let variant = service.currentModel
        let state = service.models.state(variant)
        let row: (String, StatusRow.State)
        switch state {
        case .ready where service.modelLoaded:
            row = (service.modelLoadSeconds.map { String(format: "読み込み済み（%.1f 秒）。すぐに認識できます。", $0) }
                   ?? "読み込み済みです。", .good)
        case .ready:
            row = ("読み込みを待っています。", .busy)
        case .checking:
            row = ("ファイルを照合しています。", .busy)
        case .downloading(let fraction, _):
            row = ("取得中 \(Int(fraction * 100))%", .busy)
        case .missing:
            row = ("まだありません。設定のモデルから取得してください。", .warning)
        case .failed(let message):
            row = (message, .bad)
        }
        return StatusRow(title: "音声モデル（\(variant.title)）", detail: row.0, state: row.1)
    }

    private var keyboardDetail: String {
        guard let keyboardStatus else { return "まだ一度も表示されていません。設定から追加してください。" }
        let seen = keyboardStatus.updatedAt.formatted(.relative(presentation: .named))
        return keyboardStatus.hasFullAccess
            ? "フルアクセスはオンです（最終表示 \(seen)）。"
            : "フルアクセスがオフです。設定 → 一般 → キーボード でオンにしてください。"
    }

    private var micDetail: String {
        switch micPermission {
        case .granted: "許可されています。"
        case .denied: "拒否されています。設定アプリのプライバシーから変更できます。"
        default: "まだ許可されていません。"
        }
    }

    // MARK: Try it

    private var tryItCard: some View {
        Card {
            CardHeader(title: "試し書き", symbol: "keyboard")
            TextEditor(text: $draft)
                .focused($draftFocused)
                .frame(minHeight: 80)
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("dictationField")
            HStack {
                Text("キーボードを「音声入力」に切り替えて試せます。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if !draft.isEmpty {
                    Button("消去") { draft = "" }
                        .font(.caption.weight(.semibold))
                }
            }
        }
    }

    // MARK: Recent

    private var recentCard: some View {
        Card {
            CardHeader(title: "最近の音声入力", symbol: "clock.arrow.circlepath")
            if records.isEmpty {
                Text("まだ記録がありません。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(records.prefix(3)) { record in
                    TranscriptRow(record: record)
                    if record.id != records.prefix(3).last?.id {
                        Divider()
                    }
                }
            }
        }
    }
}

/// One history entry: text, time and metrics.
struct TranscriptRow: View {
    let record: TranscriptRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(record.text)
                .font(.body)
                .lineLimit(3)
                .textSelection(.enabled)
            HStack(spacing: 10) {
                Text(record.createdAt.formatted(.relative(presentation: .named)))
                Label(record.audioSeconds.durationText, systemImage: "waveform")
                Label(String(format: "%.1f秒", record.processingSeconds), systemImage: "bolt")
                Text(record.language.shortTitle)
                if record.isFavorite {
                    Image(systemName: "star.fill").foregroundStyle(.yellow)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
