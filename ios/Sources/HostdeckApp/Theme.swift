import SwiftUI
#if canImport(HostdeckKit)
import HostdeckKit
#endif

// MARK: - Hostdeck Obsidian / Lime / Cyan Design System

enum HDTheme {
    static let bg      = Color(red: 0x0A / 255.0, green: 0x0B / 255.0, blue: 0x0F / 255.0)
    static let panel   = Color(red: 0x12 / 255.0, green: 0x14 / 255.0, blue: 0x1B / 255.0)
    static let panel2  = Color(red: 0x18 / 255.0, green: 0x1B / 255.0, blue: 0x24 / 255.0)
    static let inputBg = Color(red: 0x0B / 255.0, green: 0x0D / 255.0, blue: 0x12 / 255.0)
    static let line    = Color.white.opacity(0.08)
    static let line2   = Color.white.opacity(0.15)
    static let text    = Color(red: 0xEE / 255.0, green: 0xF1 / 255.0, blue: 0xF6 / 255.0)
    static let muted   = Color(red: 0x8B / 255.0, green: 0x93 / 255.0, blue: 0xA7 / 255.0)
    static let lime    = Color(red: 0xB8 / 255.0, green: 0xFF / 255.0, blue: 0x5C / 255.0)
    static let limeInk = Color(red: 0x10 / 255.0, green: 0x14 / 255.0, blue: 0x0A / 255.0)
    static let cyan    = Color(red: 0x5C / 255.0, green: 0xE1 / 255.0, blue: 0xFF / 255.0)
    static let red     = Color(red: 0xFF / 255.0, green: 0x6B / 255.0, blue: 0x6B / 255.0)
    static let amber   = Color(red: 0xFF / 255.0, green: 0xBE / 255.0, blue: 0x5C / 255.0)

    static let cardGradient = LinearGradient(
        colors: [panel2, panel],
        startPoint: .top,
        endPoint: .bottom
    )
}

// MARK: - Background Aurora Canvas

struct HDAuroraBackground: View {
    var body: some View {
        ZStack {
            HDTheme.bg.ignoresSafeArea()
            GeometryReader { geo in
                Circle()
                    .fill(HDTheme.cyan.opacity(0.10))
                    .frame(width: geo.size.width * 0.8, height: geo.size.width * 0.8)
                    .blur(radius: 65)
                    .offset(x: geo.size.width * 0.35, y: -geo.size.height * 0.15)
                Circle()
                    .fill(HDTheme.lime.opacity(0.07))
                    .frame(width: geo.size.width * 0.7, height: geo.size.width * 0.7)
                    .blur(radius: 70)
                    .offset(x: -geo.size.width * 0.2, y: geo.size.height * 0.08)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Cards & Stat Tiles

struct HDCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HDTheme.cyan)
                Text(title.uppercased())
                    .font(.caption.weight(.semibold))
                    .tracking(0.8)
                    .foregroundStyle(HDTheme.muted)
            }
            content
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(HDTheme.cardGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(HDTheme.line, lineWidth: 1)
        )
    }
}

struct HDStatTile: View {
    let title: String
    let icon: String
    let value: String
    let detail: String
    var fraction: Double? = nil

    private var isHot: Bool {
        guard let f = fraction else { return false }
        return f >= 0.85
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(HDTheme.muted)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(HDTheme.muted)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 23, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(HDTheme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.65)

            if let f = fraction {
                GeometryReader { geo in
                    let clamped = max(0, min(1, f))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: isHot ? [HDTheme.amber, HDTheme.red] : [HDTheme.cyan, HDTheme.lime],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(4, geo.size.width * clamped))
                    }
                }
                .frame(height: 5)
            }

            Text(detail)
                .font(.caption2)
                .foregroundStyle(HDTheme.muted)
                .lineLimit(1)
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
        .background(HDTheme.cardGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(HDTheme.line, lineWidth: 1)
        )
    }
}

struct HDMetricBox: View {
    let title: String
    let value: String
    let sub: String
    var tint: Color = HDTheme.text

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(HDTheme.muted)
                .lineLimit(1)
            Text(value)
                .font(.callout.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(sub)
                .font(.caption2)
                .foregroundStyle(HDTheme.muted)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(HDTheme.line, lineWidth: 1)
        )
    }
}

// MARK: - Custom Button Styles

struct HDPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(HDTheme.limeInk)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                HDTheme.lime.opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1.0) : 0.35),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
    }
}

struct HDSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(HDTheme.text.opacity(isEnabled ? 1.0 : 0.45))
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(
                HDTheme.panel2.opacity(configuration.isPressed ? 0.7 : 1.0),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(HDTheme.line2, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
    }
}

struct HDDangerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(HDTheme.red)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(
                HDTheme.red.opacity(configuration.isPressed ? 0.22 : 0.12),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(HDTheme.red.opacity(0.38), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
    }
}

// MARK: - Wi-Fi Signal Quality Helper

func wifiQuality(_ dbm: Double?) -> (String, Color) {
    guard let dbm else { return ("No signal", HDTheme.muted) }
    switch dbm {
    case (-55)...: return ("Excellent", HDTheme.lime)
    case (-67)..<(-55): return ("Good", HDTheme.lime)
    case (-75)..<(-67): return ("Fair", HDTheme.amber)
    default: return ("Weak", HDTheme.red)
    }
}
