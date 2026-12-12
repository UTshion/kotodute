import SwiftUI

/// Brand colors for the app UI.
enum Palette {
    static let accent = Color(red: 0.38, green: 0.36, blue: 0.98)
    static let accentSoft = Color(red: 0.55, green: 0.52, blue: 1.0)
}

/// A rounded Liquid Glass card used throughout the dashboard.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

/// Small uppercase-style header above a card's content.
struct CardHeader: View {
    let title: String
    var symbol: String?
    var trailing: String?

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol)
                    .foregroundStyle(Palette.accent)
            }
            Text(title)
                .font(.subheadline.weight(.semibold))
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A headline number with a label: the dashboard's primary unit.
struct StatTile: View {
    let title: String
    let value: String
    var unit: String?
    var caption: String?
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if let unit {
                    Text(unit)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            if let caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .accessibilityElement(children: .combine)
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

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: state.symbol)
                .font(.title3)
                .foregroundStyle(state.color)
                .symbolEffect(.rotate, isActive: state == .busy)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Soft animated background behind the glass cards.
struct AmbientBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        MeshGradient(
            width: 3, height: 3,
            points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.5], [0.6, 0.45], [1, 0.5],
                [0, 1], [0.5, 1], [1, 1],
            ],
            colors: scheme == .dark ? darkColors : lightColors
        )
        .ignoresSafeArea()
    }

    private var lightColors: [Color] {
        [
            Color(red: 0.93, green: 0.93, blue: 1.0), Color(red: 0.96, green: 0.94, blue: 1.0), Color(red: 0.90, green: 0.95, blue: 1.0),
            Color(red: 0.97, green: 0.96, blue: 1.0), Color(red: 0.88, green: 0.87, blue: 1.0), Color(red: 0.95, green: 0.97, blue: 1.0),
            Color(red: 0.98, green: 0.97, blue: 0.99), Color(red: 0.94, green: 0.95, blue: 1.0), Color(red: 0.97, green: 0.98, blue: 1.0),
        ]
    }

    private var darkColors: [Color] {
        [
            Color(red: 0.07, green: 0.06, blue: 0.16), Color(red: 0.05, green: 0.05, blue: 0.10), Color(red: 0.04, green: 0.07, blue: 0.14),
            Color(red: 0.06, green: 0.05, blue: 0.12), Color(red: 0.14, green: 0.11, blue: 0.30), Color(red: 0.04, green: 0.05, blue: 0.10),
            Color(red: 0.03, green: 0.03, blue: 0.06), Color(red: 0.06, green: 0.05, blue: 0.13), Color(red: 0.03, green: 0.04, blue: 0.08),
        ]
    }
}

extension Double {
    /// "1時間12分" / "4分" / "38秒".
    var durationText: String {
        let seconds = Int(self.rounded())
        if seconds >= 3600 { return "\(seconds / 3600)時間\((seconds % 3600) / 60)分" }
        if seconds >= 60 { return "\(seconds / 60)分\(seconds % 60 > 0 ? "\(seconds % 60)秒" : "")" }
        return "\(seconds)秒"
    }
}

extension Int {
    /// Grouped number, e.g. 12,345.
    var grouped: String { formatted(.number.grouping(.automatic)) }
}
