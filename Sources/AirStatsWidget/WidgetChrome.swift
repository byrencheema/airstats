import AppKit
import SwiftUI
import WidgetKit

/// Shared Liquid Glass chrome and the original AirStats bar language.
///
/// WidgetKit owns the glass in accented and clear appearances: it removes
/// `containerBackground` and draws the system material. On the focused desktop
/// the widget stays in full color, so that removable fill is Nord Deep
/// `#1d2129`, the same editor background as the Cursor theme on this Mac.
enum WidgetChrome {
    static let iconColumn: CGFloat = 12
    static let indent: CGFloat = 18
    static let barHeight: CGFloat = 3
    static let nordBackground = Color(red: 29 / 255, green: 33 / 255, blue: 41 / 255)
    static let nordForeground = Color(red: 216 / 255, green: 222 / 255, blue: 233 / 255)
    static let nordMuted = Color(red: 76 / 255, green: 86 / 255, blue: 106 / 255)
    static let nordBlue = Color(red: 129 / 255, green: 161 / 255, blue: 193 / 255)
    static let nordPurple = Color(red: 180 / 255, green: 142 / 255, blue: 173 / 255)
    static let nordGreen = Color(red: 163 / 255, green: 190 / 255, blue: 140 / 255)
    static let nordYellow = Color(red: 235 / 255, green: 203 / 255, blue: 139 / 255)
}

extension View {
    func airStatsWidgetBackground() -> some View {
        modifier(AirStatsWidgetChrome())
    }
}

private struct AirStatsWidgetChrome: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.widgetRenderingMode) private var renderingMode

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, usesDarkCard ? .dark : colorScheme)
            .foregroundStyle(usesDarkCard ? WidgetChrome.nordForeground : Color.primary)
            .containerBackground(for: .widget) {
                WidgetChrome.nordBackground
            }
    }

    /// Full-color desktop widgets keep their container fill. Accented glass
    /// removes it, and the system tints the labels white again.
    private var usesDarkCard: Bool {
        showsBackground && renderingMode != .accented
    }
}

enum WidgetMetricTint {
    case cpu, gpu, memory, thermal, power

    var color: Color {
        switch self {
        case .cpu: return WidgetChrome.nordBlue
        case .gpu: return WidgetChrome.nordPurple
        case .memory: return WidgetChrome.nordGreen
        case .thermal: return WidgetChrome.nordYellow
        case .power: return WidgetChrome.nordGreen
        }
    }

    var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "cube.transparent"
        case .memory: return "memorychip"
        case .thermal: return "thermometer.medium"
        case .power: return "battery.100"
        }
    }
}

/// Header, thin horizontal bar, optional supporting line: the desktop widget
/// AirStats already shipped, drawn for WidgetKit.
struct WidgetMetricModule: View {
    let title: String
    let tint: WidgetMetricTint
    let value: String
    var fraction: Double?
    var detailLabel: String?
    var detailValue: String?

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: tint.symbol)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: WidgetChrome.iconColumn)
                    .widgetAccentable()
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(value)
                    .font(.system(size: 14, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            WidgetCapacityBar(fraction: fraction, tint: barTint)
                .padding(.leading, WidgetChrome.indent)
            if let detailLabel, let detailValue {
                HStack(spacing: 8) {
                    Text(detailLabel)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(detailValue)
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.leading, WidgetChrome.indent)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }

    private var barTint: Color {
        renderingMode == .fullColor ? tint.color : .primary
    }
}

struct WidgetCapacityBar: View {
    var fraction: Double?
    var tint: Color

    var body: some View {
        GeometryReader { geometry in
            let fill = min(max(fraction ?? 0, 0), 1)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(.primary.opacity(0.12))
                Capsule(style: .continuous)
                    .fill(tint)
                    .frame(width: max(fill > 0 ? WidgetChrome.barHeight : 0,
                                      geometry.size.width * fill))
                    .widgetAccentable()
            }
        }
        .frame(height: WidgetChrome.barHeight)
        .opacity(fraction == nil ? 0 : 1)
        .accessibilityHidden(true)
    }
}
