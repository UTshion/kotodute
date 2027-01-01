import AVFAudio
import Charts
import SwiftData
import SwiftUI

/// The full analysis behind one dashboard card, on its own page. Numbers and charts only;
/// how to read them is behind the ⓘ button.
struct DashboardDetailView: View {
    let detail: DashboardDetail
    let stats: DashboardStats
    let checks: [SystemCheck]
    @Binding var micPermission: AVAudioApplication.recordPermission

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                InfoButton(text: info)
            }
        }
    }

    private var title: String {
        switch detail {
        case .saved: L("節約できた時間")
        case .characters: L("文字数")
        case .habit: L("連続")
        case .pace: L("話す速さ")
        case .speed: L("待ち時間")
        case .system: L("システム")
        }
    }

    private var info: String {
        let kana = Int(TypingEstimate.kanaPerMinute)
        let words = Int(TypingEstimate.englishWordsPerMinute)
        return switch detail {
        case .saved:
            L("同じ文を手入力したときの時間から、話した時間を引いた推定です。日本語は読みのかなを毎分 \(kana) 字のフリック入力、英語は毎分 \(words) 語として数えます。どちらもスマートフォンでの平均的な速さです。履歴を削除しても変わりません。")
        case .characters:
            L("空白を除いた文字数です。今日のリングは、直近 7 日の 1 日あたりの量に近づくと満ちます。")
        case .habit:
            L("音声入力した日が続いた日数です。今日まだ使っていなくても、昨日まで続いていれば途切れません。カレンダーは日本時間で、色が濃いほど多く入力した日です。日付をタップすると、その日の記録が出ます。")
        case .pace:
            L("同じ文を手入力する時間の何倍の速さで入力できたかです。手入力は日本語を毎分 \(kana) かな、英語を毎分 \(words) 語として、文ごとに数えています。")
        case .speed:
            L("録音を止めてから文字が入るまでの時間です。処理速度は音声の長さ ÷ 待ち時間。点線は全期間の平均です。")
        case .system:
            L("音声はキーボードの中で文字にするので、アプリを開いておく必要はありません。モデルがないときは、キーボードのマイクを押すと自動でアプリを開いて取得します。直せなかったときだけエラーが出ます。")
        }
    }

    @ViewBuilder private var content: some View {
        switch detail {
        case .saved: saved
        case .characters: characters
        case .habit: habit
        case .pace: pace
        case .speed: speed
        case .system: system
        }
    }

    // MARK: Saved

    @ViewBuilder private var saved: some View {
        Headline(value: stats.savedSeconds, format: { $0.durationText })
        FactRow(facts: [
            (L("7 日間"), stats.total(\.savedSeconds, lastDays: 7).durationText),
            (L("1 日平均"), stats.activeDays > 0 ? (stats.savedSeconds / Double(stats.activeDays)).durationText : "–"),
            (L("話した時間"), stats.totalAudioSeconds.durationText),
        ])
        Card {
            CardHeader(title: L("日ごと（分）"), symbol: "chart.bar.fill")
            DailyBars(days: stats.days, value: { $0.savedSeconds / 60 }, unit: L("分"), format: { String(format: "%.1f", $0) })
        }
    }

    // MARK: Characters

    @ViewBuilder private var characters: some View {
        HStack(alignment: .center) {
            Headline(value: Double(stats.totalCharacters), format: { Int($0).grouped }, unit: L("字"))
            Spacer()
            TodayRing(progress: stats.todayProgress)
                .frame(width: 44, height: 44)
        }
        FactRow(facts: [
            (L("今日"), L("\(stats.todayCharacters.grouped) 字")),
            (L("7 日間"), L("\(stats.characters(lastDays: 7).grouped) 字")),
            (L("35 日間"), L("\(stats.characters(lastDays: DashboardStats.dayCount).grouped) 字")),
        ])
        Card {
            CardHeader(title: L("日ごと"), symbol: "chart.bar.fill",
                       trailing: stats.weeklyChange.map { L("前週比 \(signedPercent($0))") })
            DailyBars(days: stats.days, value: { Double($0.characters) }, unit: L("字"), format: { Int($0).grouped })
        }
        Card {
            FactList(facts: [
                (L("入力した日"), L("\(stats.activeDays) 日")),
                (L("回数"), L("\(stats.totalSessions.grouped) 回")),
                (L("1 日平均"), stats.activeDays > 0 ? L("\((stats.totalCharacters / stats.activeDays).grouped) 字") : "–"),
                (L("1 回あたり"), stats.totalSessions > 0 ? L("\((stats.totalCharacters / stats.totalSessions).grouped) 字") : "–"),
                (L("最多の日"), stats.bestDay.map { L("\($0.date.formatted(.dateTime.month().day()))・\($0.characters.grouped) 字") } ?? "–"),
            ])
        }
    }

    // MARK: Habit

    @ViewBuilder private var habit: some View {
        HStack(alignment: .firstTextBaseline) {
            Headline(value: Double(stats.currentStreak), format: { "\(Int($0))" }, unit: L("日"))
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("最長").font(.caption).foregroundStyle(.secondary)
                Text("\(stats.bestStreak) 日").font(.title3.weight(.bold)).monospacedDigit()
            }
        }
        Card {
            MonthCalendar(stats: stats)
        }
        Card {
            CardHeader(title: L("時間帯"), symbol: "clock.fill",
                       trailing: stats.busiestHour.map { L("最多 \($0) 時台") })
            HourlyBars(hourly: stats.hourly)
        }
    }

    // MARK: Pace

    @ViewBuilder private var pace: some View {
        if stats.speakingPace > 0 {
            Headline(value: stats.typingMultiple, format: { String(format: "×%.1f", $0) })
            Card {
                PaceComparison(typing: stats.typingPace, pace: stats.speakingPace)
                    .padding(.vertical, 4)
            }
        } else {
            Headline(value: 0, format: { _ in "–" })
        }
        Card {
            CardHeader(title: L("日ごと（字/分）"), symbol: "chart.xyaxis.line")
            DailyLine(days: stats.days, value: \.pace, unit: L("字/分"), format: { "\(Int($0))" })
        }
        Card {
            FactList(facts: [
                (L("話した時間"), stats.totalAudioSeconds.durationText),
                (L("1 回の長さ"), stats.totalSessions > 0 ? (stats.totalAudioSeconds / Double(stats.totalSessions)).durationText : "–"),
                (L("最長の録音"), stats.longestRecording.durationText),
            ])
        }
    }

    // MARK: Speed

    @ViewBuilder private var speed: some View {
        if stats.averageWait > 0 {
            Headline(value: stats.recentAverageWait, format: { String(format: "%.2f", $0) }, unit: L("秒"))
        } else {
            Headline(value: 0, format: { _ in "–" })
        }
        FactRow(facts: [
            (L("全期間"), stats.averageWait > 0 ? L("\(decimal(stats.averageWait, 2)) 秒") : "–"),
            (L("処理速度"), stats.speedFactor > 0 ? L("\(decimal(stats.speedFactor, 0)) 倍速") : "–"),
            (L("最長"), stats.days.map(\.longestWait).max().map { $0 > 0 ? L("\(decimal($0, 1)) 秒") : "–" } ?? "–"),
        ])
        Card {
            CardHeader(title: L("日ごと（秒）"), symbol: "chart.xyaxis.line")
            DailyLine(days: stats.days, value: \.averageWait, unit: L("秒"), format: { String(format: "%.2f", $0) },
                      reference: stats.averageWait > 0 ? stats.averageWait : nil)
        }
    }

    // MARK: System

    @ViewBuilder private var system: some View {
        Card {
            ForEach(checks) { check in
                StatusRow(title: check.title, detail: check.detail, state: check.state, progress: check.progress)
                if check.id != checks.last?.id { Divider() }
            }
            if micPermission == .undetermined {
                Button("マイクを許可") {
                    AVAudioApplication.requestRecordPermission { granted in
                        Task { @MainActor in micPermission = granted ? .granted : .denied }
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.top, 8)
    }
}

// MARK: - Building blocks

private struct Headline: View {
    let value: Double
    let format: (Double) -> String
    var unit: String?

    var body: some View {
        CountingNumber(value: value, format: format, unit: unit,
                       size: .system(size: 40, weight: .bold, design: .rounded))
            .padding(.top, 8)
    }
}

/// Three numbers side by side.
private struct FactRow: View {
    let facts: [(String, String)]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(facts, id: \.0) { fact in
                VStack(alignment: .leading, spacing: 2) {
                    Text(fact.0).font(.caption).foregroundStyle(.secondary)
                    Text(fact.1).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct FactList: View {
    let facts: [(String, String)]

    var body: some View {
        VStack(spacing: 10) {
            ForEach(facts, id: \.0) { fact in
                HStack {
                    Text(fact.0).foregroundStyle(.secondary)
                    Spacer()
                    Text(fact.1).monospacedDigit()
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Remembers the day a chart was last touched, so its details stay on screen after the finger
/// lifts. Touching the same day again hides them.
private struct PinnedSelection<Value: Hashable>: ViewModifier {
    @Binding var selection: Value?
    @Binding var pinned: Value?
    let normalize: (Value) -> Value

    func body(content: Content) -> some View {
        content
            .onChange(of: selection) { old, new in
                guard let new else { return }
                let value = normalize(new)
                // A new touch (not a drag) on the pinned value closes it.
                pinned = old == nil && pinned == value ? nil : value
            }
            .sensoryFeedback(.selection, trigger: pinned)
    }
}

/// Everything recorded on one day, shown over a chart when its day is tapped.
struct DayCallout: View {
    let day: DashboardStats.Day

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(JapanCalendar.dayTitle(day.date))
                .font(.caption.weight(.semibold))
            if day.sessions == 0 {
                Text("記録なし")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                    row(L("文字数"), L("\(day.characters.grouped) 字"))
                    row(L("回数"), L("\(day.sessions) 回"))
                    row(L("話した時間"), day.audioSeconds.durationText)
                    row(L("節約"), day.savedSeconds.durationText)
                    if let wait = day.averageWait {
                        row(L("待ち時間"), L("\(decimal(wait, 1)) 秒"))
                    }
                }
            }
        }
        .padding(10)
        .fixedSize()
        .callout()
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit().gridColumnAlignment(.trailing)
        }
        .font(.caption2)
    }
}

private extension View {
    /// A small floating panel over a chart.
    func callout() -> some View {
        background(.regularMaterial, in: .rect(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
    }
}

private extension Date {
    var startOfDay: Date { Calendar.current.startOfDay(for: self) }
}

/// Daily bars. Tapping a bar pins that day's details over the chart.
private struct DailyBars: View {
    let days: [DashboardStats.Day]
    let value: (DashboardStats.Day) -> Double
    let unit: String
    let format: (Double) -> String
    @State private var selection: Date?
    @State private var pinned: Date?

    var body: some View {
        let selected = pinned.flatMap { date in days.first { $0.date == date } }
        Chart(days) { day in
            BarMark(x: .value("日付", day.date, unit: .day), y: .value(unit, value(day)), width: .ratio(0.6))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                .foregroundStyle(Palette.accent.opacity(selected == nil || selected?.id == day.id ? 1 : 0.35))
            if let selected, selected.id == day.id {
                RuleMark(x: .value("日付", day.date, unit: .day))
                    .foregroundStyle(.secondary.opacity(0.3))
                    .zIndex(-1)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        DayCallout(day: day)
                    }
            }
        }
        .chartXSelection(value: $selection)
        .modifier(PinnedSelection(selection: $selection, pinned: $pinned, normalize: \.startOfDay))
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                AxisValueLabel(format: .dateTime.month(.defaultDigits).day(), centered: true)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.secondary.opacity(0.25))
                AxisValueLabel()
            }
        }
        .frame(height: 180)
        .padding(.top, 24)
    }
}

/// Daily values as a line; days without a value leave a gap rather than reading as zero.
/// Tapping a point pins that day's details over the chart.
private struct DailyLine: View {
    let days: [DashboardStats.Day]
    let value: KeyPath<DashboardStats.Day, Double?>
    let unit: String
    let format: (Double) -> String
    var reference: Double?
    @State private var selection: Date?
    @State private var pinned: Date?

    var body: some View {
        let points = days.filter { $0[keyPath: value] != nil }
        let selected = pinned.flatMap { date in points.first { $0.date == date } }
        if points.isEmpty {
            Text("記録がまだありません。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 80)
        } else {
            Chart {
                if let reference {
                    RuleMark(y: .value("平均", reference))
                        .foregroundStyle(.secondary.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .annotation(position: .top, alignment: .leading) {
                            Text("全期間平均").font(.caption2).foregroundStyle(.secondary)
                        }
                }
                ForEach(points) { day in
                    LineMark(x: .value("日付", day.date, unit: .day), y: .value(unit, day[keyPath: value] ?? 0))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("日付", day.date, unit: .day), y: .value(unit, day[keyPath: value] ?? 0))
                        .symbolSize(selected?.id == day.id ? 80 : 30)
                }
                if let selected {
                    RuleMark(x: .value("日付", selected.date, unit: .day))
                        .foregroundStyle(.secondary.opacity(0.3))
                        .zIndex(-1)
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                            DayCallout(day: selected)
                        }
                }
            }
            .foregroundStyle(Palette.accent)
            .chartXScale(domain: (days.first?.date ?? .now)...(days.last?.date ?? .now))
            .chartXSelection(value: $selection)
            .modifier(PinnedSelection(selection: $selection, pinned: $pinned, normalize: \.startOfDay))
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.secondary.opacity(0.25))
                    AxisValueLabel()
                }
            }
            .frame(height: 180)
            .padding(.top, 24)
        }
    }
}

/// One month at a time in Japan time, like a wall calendar: a deeper color means more
/// characters that day, and tapping a day shows what was recorded on it.
private struct MonthCalendar: View {
    let stats: DashboardStats
    @State private var month = JapanCalendar.startOfMonth(.now)
    @State private var pinned: Date?

    var body: some View {
        let calendar = JapanCalendar.calendar
        let today = calendar.startOfDay(for: .now)
        let thisMonth = JapanCalendar.startOfMonth(today)
        let firstMonth = JapanCalendar.startOfMonth(stats.firstRecordedDate ?? today)
        let grid = JapanCalendar.monthGrid(for: month)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

        VStack(spacing: 10) {
            HStack {
                Text(JapanCalendar.monthTitle(month))
                    .font(.headline)
                    .contentTransition(.numericText())
                Spacer()
                Button { step(-1) } label: { Image(systemName: "chevron.left") }
                    .disabled(month <= firstMonth)
                    .accessibilityLabel("前の月")
                Button { step(1) } label: { Image(systemName: "chevron.right") }
                    .disabled(month >= thisMonth)
                    .accessibilityLabel("次の月")
            }
            .buttonStyle(.borderless)
            .font(.body.weight(.semibold))

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(JapanCalendar.weekdaySymbols.enumerated()), id: \.offset) { index, symbol in
                    Text(symbol)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(weekdayColor(column: index))
                }
                ForEach(Array(grid.enumerated()), id: \.offset) { index, date in
                    if let date {
                        cell(date, column: index % 7, today: today)
                    } else {
                        Color.clear.frame(height: 40)
                    }
                }
            }
            .sensoryFeedback(.selection, trigger: pinned)

            HStack(spacing: 4) {
                Spacer()
                Text("少").font(.caption2).foregroundStyle(.secondary)
                ForEach(0..<5, id: \.self) { step in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(step == 0 ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(heat(step: step)))
                        .frame(width: 12, height: 12)
                }
                Text("多").font(.caption2).foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
        }
        // Swiping sideways turns the page, like the system calendar.
        .gesture(DragGesture(minimumDistance: 30).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) else { return }
            let next = value.translation.width < 0 ? 1 : -1
            if next > 0 ? month < thisMonth : month > firstMonth { step(next) }
        })
    }

    private func cell(_ date: Date, column: Int, today: Date) -> some View {
        let day = stats.day(on: date)
        let future = date > today
        let isToday = date == today
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Text("\(JapanCalendar.calendar.component(.day, from: date))")
            .font(.caption.weight(isToday ? .bold : .regular))
            .monospacedDigit()
            .foregroundStyle(future ? AnyShapeStyle(.tertiary) : AnyShapeStyle(day.characters > 0 ? .primary : weekdayColor(column: column)))
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(shape.fill(fill(day: day, future: future)))
            .overlay {
                if isToday {
                    TodayOutline(radius: 8, lineWidth: 1.5, pulses: day.sessions == 0)
                }
            }
            .overlay(alignment: calloutAlignment(column: column)) {
                if pinned == date {
                    DayCallout(day: day)
                        .alignmentGuide(.top) { $0[.bottom] + 6 }
                        .allowsHitTesting(false)
                }
            }
            .zIndex(pinned == date ? 1 : 0)
            .contentShape(.rect)
            .onTapGesture {
                guard !future else { return }
                pinned = pinned == date ? nil : date
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(JapanCalendar.dayTitle(date))、\(day.characters) 字")
            .accessibilityAddTraits(.isButton)
    }

    private func step(_ months: Int) {
        guard let next = JapanCalendar.calendar.date(byAdding: .month, value: months, to: month) else { return }
        pinned = nil
        withAnimation(.snappy) { month = next }
    }

    /// Sundays in red and Saturdays in blue, as Japanese calendars print them.
    private func weekdayColor(column: Int) -> Color {
        switch (JapanCalendar.calendar.firstWeekday - 1 + column) % 7 {
        case 0: .red
        case 6: .blue
        default: .secondary
        }
    }

    /// Keeps the callout of an edge column inside the card.
    private func calloutAlignment(column: Int) -> Alignment {
        switch column {
        case 0...1: .topLeading
        case 5...6: .topTrailing
        default: .top
        }
    }

    private func fill(day: DashboardStats.Day, future: Bool) -> AnyShapeStyle {
        if future { return AnyShapeStyle(.clear) }
        guard day.characters > 0 else { return AnyShapeStyle(.fill.tertiary) }
        // Four steps of one hue so a busy day stands out without a legend of colors.
        let step = min(4, max(1, Int((Double(day.characters) / Double(stats.peakCharacters) * 4).rounded(.up))))
        return AnyShapeStyle(heat(step: step))
    }

    private func heat(step: Int) -> Color {
        Palette.reward.opacity(0.25 + Double(step) * 0.1875)
    }
}

/// Today's cell is outlined; until something is dictated, the outline breathes.
struct TodayOutline: View {
    let radius: CGFloat
    let lineWidth: CGFloat
    let pulses: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if pulses {
            shape.strokeBorder(Palette.reward, lineWidth: lineWidth)
                .phaseAnimator([1.0, 0.3]) { view, opacity in view.opacity(opacity) }
                    animation: { _ in .easeInOut(duration: 1.2) }
        } else {
            shape.strokeBorder(.primary.opacity(0.6), lineWidth: lineWidth)
        }
    }
}

/// Sessions by hour. Tapping an hour pins its count over the chart.
private struct HourlyBars: View {
    let hourly: [Int]
    @State private var selection: Int?
    @State private var pinned: Int?

    var body: some View {
        let peak = hourly.max() ?? 0
        Chart(Array(hourly.enumerated()), id: \.offset) { hour, count in
            BarMark(x: .value("時", hour), y: .value("回数", count), width: .fixed(7))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3))
                .foregroundStyle(Palette.accent.opacity(opacity(hour: hour, count: count, peak: peak)))
            if pinned == hour {
                RuleMark(x: .value("時", hour))
                    .foregroundStyle(.secondary.opacity(0.3))
                    .zIndex(-1)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(hour) 時台").font(.caption.weight(.semibold))
                            Text("\(count) 回").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .padding(8)
                        .fixedSize()
                        .callout()
                    }
            }
        }
        .chartXScale(domain: -0.5...23.5)
        .chartXSelection(value: $selection)
        .modifier(PinnedSelection(selection: $selection, pinned: $pinned, normalize: { min(23, max(0, $0)) }))
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                AxisValueLabel { Text("\(value.as(Int.self) ?? 0)時") }
            }
        }
        .chartYAxis(.hidden)
        .frame(height: 110)
        .padding(.top, 24)
        .accessibilityLabel("時間帯ごとの音声入力の回数")
    }

    private func opacity(hour: Int, count: Int, peak: Int) -> Double {
        if let pinned { return pinned == hour ? 1 : 0.35 }
        return count == peak && peak > 0 ? 1 : 0.45
    }
}

#Preview("Habit") {
    let container = try! ModelContainer(
        for: TranscriptRecord.self, UsageDay.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    // Built directly, not through UsageLedger.record: previews on a device run inside the app,
    // and the ledger would add these made-up waits to the app's real recent waits.
    let calendar = Calendar.current
    for offset in 0..<30 where offset % 5 != 3 {
        guard let date = calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: .now)) else { continue }
        let day = UsageDay(day: date)
        day.sessions = 1
        day.characters = 60 + (offset * 37) % 220
        day.audioSeconds = 30
        day.hourlySessions[(9 + offset) % 24] = 1
        container.mainContext.insert(day)
    }
    let usage = (try? container.mainContext.fetch(FetchDescriptor<UsageDay>())) ?? []
    return NavigationStack {
        DashboardDetailView(detail: .habit, stats: DashboardStats(usage: usage), checks: [],
                            micPermission: .constant(.granted))
    }
}
