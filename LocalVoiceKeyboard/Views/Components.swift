import SwiftUI

/// App colors. The system accent keeps the app consistent with iOS; status colors stay reserved
/// for state (good, warning, bad).
enum Palette {
    static let accent = Color.accentColor
    /// Streaks and achievements: a reward color that is not a status color.
    static let reward = Color.orange
}

/// A content card on the grouped background. Content uses solid materials; Liquid Glass is
/// kept for controls and overlays.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(padding)
        // Fills the row height in a grid so side-by-side cards line up.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22, style: .continuous))
    }
}

/// Header above a card's content. Cards that open details show a chevron.
struct CardHeader: View {
    let title: String
    var symbol: String?
    var symbolColor: Color = Palette.accent
    var trailing: String?
    var showsChevron = false

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol)
                    .foregroundStyle(symbolColor)
            }
            Text(title)
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// A headline number with its unit.
struct BigNumber: View {
    let value: String
    var unit: String?
    var size: Font = .system(.title, design: .rounded, weight: .bold)

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(size)
                .monospacedDigit()
                .contentTransition(.numericText())
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if let unit {
                Text(unit)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Status row: icon, title, detail, and a state label (never color alone).
struct StatusRow: View {
    enum State {
        case good, warning, bad, busy

        var color: Color {
            switch self {
            case .good: .green
            case .warning: .orange
            case .bad: .red
            case .busy: .blue
            }
        }

        var symbol: String {
            switch self {
            case .good: "checkmark.circle.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .bad: "xmark.octagon.fill"
            case .busy: "arrow.triangle.2.circlepath"
            }
        }
    }

    let title: String
    let detail: String
    let state: State
    /// 0...1 while the amount of work is known; draws a bar under the detail.
    var progress: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: state.symbol)
                .font(.title3)
                .foregroundStyle(state.color)
                .symbolEffect(.rotate, isActive: state == .busy && !reduceMotion)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let progress {
                    // The detail already states the percentage to VoiceOver.
                    ProgressView(value: progress)
                        .animation(reduceMotion ? nil : .linear(duration: 0.3), value: progress)
                        .padding(.top, 4)
                        .accessibilityHidden(true)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

extension Double {
    /// "1時間12分" / "4分" / "38秒".
    var durationText: String {
        let seconds = Int(self.rounded())
        if seconds >= 3600 { return L("\(seconds / 3600)時間\((seconds % 3600) / 60)分") }
        if seconds >= 60, seconds % 60 > 0 { return L("\(seconds / 60)分\(seconds % 60)秒") }
        if seconds >= 60 { return L("\(seconds / 60)分") }
        return L("\(seconds)秒")
    }
}

extension Int {
    /// Grouped number, e.g. 12,345.
    var grouped: String { formatted(.number.grouping(.automatic)) }
}

/// "42%"
func percent(_ share: Double) -> String { "\(Int(share * 100))%" }

/// "+12%" / "−8%"
func signedPercent(_ change: Double) -> String { "\(change >= 0 ? "+" : "−")\(Int((abs(change) * 100).rounded()))%" }

/// An ⓘ button: explanations stay out of the way until asked for.
struct InfoButton: View {
    let text: String
    @State private var isShown = false

    var body: some View {
        Button {
            isShown = true
        } label: {
            Image(systemName: "info.circle")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("説明")
        .popover(isPresented: $isShown) {
            Text(Self.oneSentencePerLine(text))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .padding()
                .frame(idealWidth: 320)
                .presentationCompactAdaptation(.popover)
        }
    }
}

extension InfoButton {
    /// Puts each sentence on its own line so an explanation reads as a short list.
    /// English sentences end in ". ", and the space becomes the line break.
    static func oneSentencePerLine(_ text: String) -> String {
        var result = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            if character == " ", index > 0, characters[index - 1] == "." {
                result.append("\n")
                continue
            }
            result.append(character)
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            // Break after a full stop, unless a closing bracket belongs to the same sentence.
            if character == "。", let next, next != "\n", next != "」", next != "）" {
                result.append("\n")
            }
        }
        return result
    }
}

/// A section header with an ⓘ next to the title.
struct InfoHeader: View {
    let title: String
    let info: String

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
            InfoButton(text: info)
                .textCase(nil)
        }
    }
}

/// A number that counts up to its value when it first appears and when it changes, so
/// progress feels earned rather than just printed.
struct CountingNumber: View {
    let value: Double
    let format: (Double) -> String
    var unit: String?
    var size: Font = .system(.title, design: .rounded, weight: .bold)
    @State private var shown: Double = 0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            CountingText(value: shown, format: format)
                .font(size)
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if let unit {
                Text(unit)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { withAnimation(.easeOut(duration: 0.9)) { shown = value } }
        .onChange(of: value) { _, new in withAnimation(.easeOut(duration: 0.6)) { shown = new } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(format(value))\(unit ?? "")")
    }
}

private struct CountingText: View, Animatable {
    var value: Double
    let format: (Double) -> String

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(format(value))
    }
}
