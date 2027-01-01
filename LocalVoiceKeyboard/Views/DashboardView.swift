import AVFAudio
import Charts
import SwiftData
import SwiftUI

/// The pages a dashboard card opens.
enum DashboardDetail: String, Identifiable, Hashable {
    case saved, characters, habit, pace, speed, system
    var id: String { rawValue }
}

/// Usage at a glance. Each card is a summary; tapping it opens the full analysis on its own
/// page, so the screen stays short and every number can still be explored.
struct DashboardView: View {
    @Environment(DictationService.self) private var service
    @Query(sort: \UsageDay.day) private var usage: [UsageDay]
    @Query(Self.recentDescriptor) private var recent: [TranscriptRecord]
    @State private var keyboardStatus = DictationChannel.readKeyboardStatus()
    @State private var micPermission = AVAudioApplication.shared.recordPermission
    @State private var detail: DashboardDetail?
    @State private var draft = ""
    @FocusState private var draftFocused: Bool
    @Namespace private var zoom

    private static var recentDescriptor: FetchDescriptor<TranscriptRecord> {
        var descriptor = FetchDescriptor<TranscriptRecord>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        descriptor.fetchLimit = 3
        return descriptor
    }

    var body: some View {
        // One row per day, so this stays cheap however long the app is used.
        let stats = DashboardStats(usage: usage)
        let checks = systemChecks
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    statusStrip
                    tile(.saved) { SavedCard(stats: stats) }
                    Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                        GridRow {
                            tile(.characters) { CharactersCard(stats: stats) }
                            tile(.habit) { HabitCard(stats: stats) }
                        }
                        GridRow {
                            tile(.pace) { PaceCard(stats: stats) }
                            tile(.speed) { SpeedCard(stats: stats, recentWaits: UsageLedger.recentWaits) }
                        }
                    }
                    tile(.system) { SystemSummaryCard(checks: checks) }
                    tryItCard
                    recentCard
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            // Tapping anywhere outside the text field hides the keyboard, like a browser.
            // A simultaneous gesture leaves buttons and links inside the cards working.
            .simultaneousGesture(TapGesture().onEnded { draftFocused = false })
            .background(Color(.systemGroupedBackground))
            .navigationTitle("音声入力")
            .refreshable { refresh() }
            .onAppear { refresh() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                refresh()
            }
            .navigationDestination(item: $detail) { item in
                DashboardDetailView(detail: item, stats: stats, checks: checks, micPermission: $micPermission)
                    .navigationTransition(.zoom(sourceID: item, in: zoom))
            }
            .sensoryFeedback(.selection, trigger: detail) { _, new in new != nil }
        }
    }

    private func refresh() {
        keyboardStatus = DictationChannel.readKeyboardStatus()
        micPermission = AVAudioApplication.shared.recordPermission
    }

    /// A card that opens its page, zooming out of the card.
    private func tile<Content: View>(_ item: DashboardDetail, @ViewBuilder content: () -> Content) -> some View {
        Button { detail = item } label: { content() }
            .buttonStyle(CardButtonStyle())
            .matchedTransitionSource(id: item, in: zoom)
            .accessibilityIdentifier("card-\(item.rawValue)")
    }

    private var statusStrip: some View {
        HStack(spacing: 8) {
            ActivityBadge()
            Spacer()
            Text(service.currentModel.title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.fill.tertiary, in: .capsule)
        }
        .padding(.top, 4)
    }

    // MARK: System checks

    private var systemChecks: [SystemCheck] {
        [
            modelCheck,
            SystemCheck(title: L("キーボード"), detail: keyboardDetail,
                        state: keyboardStatus?.hasFullAccess == true ? .good : .warning),
            SystemCheck(title: L("マイク"), detail: micDetail,
                        state: micPermission == .granted ? .good : (micPermission == .denied ? .bad : .warning)),
        ]
    }

    private var modelCheck: SystemCheck {
        let variant = service.currentModel
        let row: (String, StatusRow.State)
        var progress: Double?
        switch service.models.state(variant) {
        case .ready:
            row = (L("使用可能"), .good)
        case .checking:
            row = (L("照合中"), .busy)
        case .downloading(let fraction, _):
            row = (L("取得中 \(percent(fraction))"), .busy)
            progress = fraction
        case .missing:
            row = (L("使用不可（モデル未取得）"), .bad)
        case .failed(let message):
            row = (message, .bad)
        }
        return SystemCheck(title: L("モデル"), detail: row.0, state: row.1, progress: progress)
    }

    private var keyboardDetail: String {
        guard let keyboardStatus else { return L("未追加") }
        return keyboardStatus.hasFullAccess ? L("フルアクセス オン") : L("フルアクセス オフ")
    }

    private var micDetail: String {
        switch micPermission {
        case .granted: L("許可済み")
        case .denied: L("拒否")
        default: L("未許可")
        }
    }

    // MARK: Try it

    private var tryItCard: some View {
        Card {
            HStack {
                CardHeader(title: L("試し書き"), symbol: "keyboard")
                if !draft.isEmpty {
                    Button("消去") { draft = "" }
                        .font(.caption.weight(.semibold))
                }
            }
            TextEditor(text: $draft)
                .focused($draftFocused)
                .frame(minHeight: 80)
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("dictationField")
        }
    }

    // MARK: Recent

    private var recentCard: some View {
        Card {
            CardHeader(title: L("最近の音声入力"), symbol: "clock.arrow.circlepath")
            if recent.isEmpty {
                Text("まだありません")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(recent) { record in
                    TranscriptRow(record: record)
                    if record.id != recent.last?.id {
                        Divider()
                    }
                }
            }
        }
    }
}

// MARK: - Summary cards

/// Hero: time saved, with the last seven days so the trend is visible at a glance.
private struct SavedCard: View {
    let stats: DashboardStats

    var body: some View {
        Card(padding: 18) {
            CardHeader(title: L("節約できた時間"), symbol: "hourglass", showsChevron: true)
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    CountingNumber(value: stats.savedSeconds, format: { $0.durationText },
                                   size: .system(size: 40, weight: .bold, design: .rounded))
                    Text("7 日間 \(stats.total(\.savedSeconds, lastDays: 7).durationText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let change = stats.weeklyChange {
                        ChangeLabel(change: change)
                    }
                }
                Spacer(minLength: 0)
                MiniBars(days: Array(stats.week), value: { $0.savedSeconds / 60 })
                    .frame(width: 128, height: 64)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Total characters, and a ring that fills as today approaches a usual day.
private struct CharactersCard: View {
    let stats: DashboardStats

    var body: some View {
        Card(padding: 14) {
            CardHeader(title: L("文字数"), symbol: "character.cursor.ibeam", showsChevron: true)
            CountingNumber(value: Double(stats.totalCharacters), format: { Int($0).grouped }, unit: L("字"))
            Spacer(minLength: 0)
            // Today sits in the bottom-right corner, apart from the all-time total.
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    Text("今日")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text("\(stats.todayCharacters.grouped) 字")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                }
                TodayRing(progress: stats.todayProgress)
                    .frame(width: 20, height: 20)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Fills towards a usual day's amount; past it, the ring closes and glows.
struct TodayRing: View {
    let progress: Double
    @State private var shown: Double = 0

    var body: some View {
        ZStack {
            Circle().stroke(.fill.tertiary, lineWidth: 3)
            Circle()
                .trim(from: 0, to: min(1, shown))
                .stroke(Palette.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if progress >= 1 {
                Image(systemName: "checkmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Palette.accent)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .shadow(color: progress >= 1 ? Palette.accent.opacity(0.5) : .clear, radius: 4)
        .onAppear { withAnimation(.spring(duration: 0.9).delay(0.15)) { shown = progress } }
        .onChange(of: progress) { _, new in withAnimation(.spring(duration: 0.6)) { shown = new } }
        .accessibilityHidden(true)
    }
}

/// Streak, with this week (Sunday to Saturday, Japan time) underneath: a deeper color is a
/// busier day, and today's outline breathes until something is dictated.
private struct HabitCard: View {
    let stats: DashboardStats

    var body: some View {
        Card(padding: 14) {
            CardHeader(title: L("連続"), symbol: "flame.fill", symbolColor: Palette.reward, showsChevron: true)
            CountingNumber(value: Double(stats.currentStreak), format: { "\(Int($0))" }, unit: L("日"))
            Spacer(minLength: 0)
            WeekStrip(stats: stats)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct WeekStrip: View {
    let stats: DashboardStats

    var body: some View {
        let calendar = JapanCalendar.calendar
        let today = calendar.startOfDay(for: .now)
        let symbols = JapanCalendar.weekdaySymbols
        HStack(spacing: 4) {
            ForEach(JapanCalendar.week(containing: today), id: \.self) { date in
                let day = stats.day(on: date)
                let future = date > today
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(fill(day, future: future))
                        .frame(height: 16)
                        .overlay {
                            if date == today {
                                TodayOutline(radius: 4, lineWidth: 1.5, pulses: day.sessions == 0)
                            }
                        }
                    Text(symbols[(calendar.component(.weekday, from: date) - 1) % 7])
                        .font(.system(size: 9, weight: date == today ? .bold : .regular))
                        .foregroundStyle(date == today ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private func fill(_ day: DashboardStats.Day, future: Bool) -> AnyShapeStyle {
        if future { return AnyShapeStyle(.fill.quaternary) }
        guard day.characters > 0 else { return AnyShapeStyle(.fill.tertiary) }
        let step = min(4, max(1, Int((Double(day.characters) / Double(stats.peakCharacters) * 4).rounded(.up))))
        return AnyShapeStyle(Palette.reward.opacity(0.25 + Double(step) * 0.1875))
    }
}

private struct PaceCard: View {
    let stats: DashboardStats

    var body: some View {
        Card(padding: 14) {
            CardHeader(title: L("話す速さ"), symbol: "speedometer", showsChevron: true)
            if stats.speakingPace > 0 {
                CountingNumber(value: stats.typingMultiple, format: { String(format: "×%.1f", $0) })
                Spacer(minLength: 0)
                PaceComparison(typing: stats.typingPace, pace: stats.speakingPace, compact: true)
            } else {
                BigNumber(value: "–")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SpeedCard: View {
    let stats: DashboardStats
    let recentWaits: [Double]

    var body: some View {
        Card(padding: 14) {
            CardHeader(title: L("待ち時間"), symbol: "bolt.fill", showsChevron: true)
            if stats.averageWait > 0 {
                CountingNumber(value: stats.recentAverageWait, format: { String(format: "%.1f", $0) }, unit: L("秒"))
                Spacer(minLength: 0)
                WaitBars(waits: recentWaits)
                    .frame(height: 28)
            } else {
                BigNumber(value: "–")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The waits of the last dictations, newest on the right and highlighted: a short bar is a
/// fast result, so the row shows at a glance whether dictation stays quick.
struct WaitBars: View {
    let waits: [Double]

    var body: some View {
        let slots = UsageLedger.recentWaitCount
        let padded = Array(repeating: Double?.none, count: max(0, slots - waits.count)) + waits.suffix(slots).map(Optional.some)
        // At least a second of headroom, so near-instant waits stay short instead of filling the bar.
        let top = max(1, waits.max() ?? 1)
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(padded.enumerated()), id: \.offset) { index, wait in
                let isLatest = index == padded.count - 1 && wait != nil
                Capsule()
                    .fill(wait == nil ? AnyShapeStyle(.fill.quaternary)
                          : isLatest ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(Palette.accent.opacity(0.35)))
                    .frame(maxWidth: .infinity)
                    .frame(height: max(4, 28 * (wait ?? 0) / top))
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

private struct SystemSummaryCard: View {
    let checks: [SystemCheck]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let issues = checks.filter { $0.state != .good }
        let worst: StatusRow.State = issues.contains { $0.state == .bad } ? .bad
            : issues.contains { $0.state == .warning } ? .warning
            : issues.isEmpty ? .good : .busy
        let progress = checks.compactMap(\.progress).first
        Card(padding: 14) {
            HStack(spacing: 12) {
                Image(systemName: worst.symbol)
                    .font(.title3)
                    .foregroundStyle(worst.color)
                    .symbolEffect(.rotate, isActive: worst == .busy && !reduceMotion)
                Text(issues.isEmpty ? L("すべて正常") : issues.map(\.title).joined(separator: L("・")))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let progress {
                    Text("取得中 \(percent(progress))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            if let progress {
                ProgressView(value: progress)
                    .animation(reduceMotion ? nil : .linear(duration: 0.3), value: progress)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Small visualizations

/// Seven bars; today is emphasised.
struct MiniBars: View {
    let days: [DashboardStats.Day]
    let value: (DashboardStats.Day) -> Double

    var body: some View {
        Chart(days) { day in
            BarMark(x: .value("日", day.date, unit: .day), y: .value("値", value(day)), width: .ratio(0.6))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3))
                .foregroundStyle(Palette.accent.opacity(day.id == days.last?.id ? 1 : 0.45))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .accessibilityHidden(true)
    }
}

/// Typing versus speaking, in characters per minute: two labelled tracks of the same length,
/// so the short typing bar reads as slow rather than as a layout glitch.
struct PaceComparison: View {
    /// Characters per minute had the same text been typed.
    let typing: Double
    let pace: Double
    var compact = false

    var body: some View {
        let top = max(typing, pace, 1)
        Grid(alignment: .leading, horizontalSpacing: compact ? 8 : 12, verticalSpacing: compact ? 6 : 14) {
            track(L("手入力"), value: typing, fraction: typing / top, style: AnyShapeStyle(.gray.opacity(0.6)))
            track(L("音声"), value: pace, fraction: pace / top, style: AnyShapeStyle(Palette.accent))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("手入力 毎分 \(Int(typing)) 字、音声 毎分 \(Int(pace)) 字")
    }

    private func track(_ title: String, value: Double, fraction: Double, style: AnyShapeStyle) -> some View {
        let height: CGFloat = compact ? 8 : 12
        return GridRow {
            Text(title)
                .font(compact ? .caption2 : .subheadline)
                .foregroundStyle(.secondary)
            Capsule()
                .fill(.fill.tertiary)
                .frame(height: height)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(style)
                            .frame(width: max(height, proxy.size.width * min(1, fraction)))
                    }
                }
            if !compact {
                Text("\(Int(value)) 字/分")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .gridColumnAlignment(.trailing)
            }
        }
    }
}

/// "+12%" / "−8%" against the previous week; direction is shown by the arrow, not only by color.
struct ChangeLabel: View {
    let change: Double

    var body: some View {
        let up = change >= 0
        Label("前週比 \(signedPercent(change))",
              systemImage: up ? "arrow.up.right" : "arrow.down.right")
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
    }
}

/// Presses a card in slightly, like a system platter.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.primary)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// One line of the system status.
struct SystemCheck: Identifiable {
    let title: String
    let detail: String
    let state: StatusRow.State
    /// 0...1 while something is being downloaded.
    var progress: Double?
    var id: String { title }
}

/// The service state, observed separately from the history-driven parts of the dashboard.
private struct ActivityBadge: View {
    @Environment(DictationService.self) private var service

    var body: some View {
        let (text, symbol, color): (String, String, Color) = switch service.models.state(service.currentModel) {
        case .ready: (L("使用可能"), "checkmark.circle.fill", .green)
        case .checking: (L("照合中"), "arrow.triangle.2.circlepath", .blue)
        case .downloading: (L("取得中"), "arrow.down.circle.fill", .blue)
        case .missing, .failed: (L("使用不可"), "xmark.circle.fill", .red)
        }
        return Label(text, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.fill.tertiary, in: .capsule)
            .accessibilityIdentifier("serviceActivity")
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
                Label("\(decimal(record.processingSeconds, 1))秒", systemImage: "bolt")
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

#Preview {
    let container = try! ModelContainer(
        for: TranscriptRecord.self, UsageDay.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    // Built directly, not through UsageLedger.record: previews on a device run inside the app,
    // and the ledger would add these made-up waits to the app's real recent waits.
    let calendar = Calendar.current
    for offset in 1..<30 where offset % 5 != 3 {
        guard let date = calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: .now)) else { continue }
        let day = UsageDay(day: date)
        day.sessions = 1 + offset % 4
        day.characters = day.sessions * (60 + (offset * 37) % 220)
        day.audioSeconds = Double(day.sessions) * (12 + Double(offset % 7) * 4)
        day.typingSeconds = Double(day.characters)
        day.savedSeconds = day.typingSeconds - day.audioSeconds
        day.timedSessions = day.sessions
        day.waitSeconds = Double(day.sessions) * (0.25 + Double(offset % 5) * 0.08)
        container.mainContext.insert(day)
    }
    return DashboardView()
        .environment(DictationService())
        .modelContainer(container)
}
