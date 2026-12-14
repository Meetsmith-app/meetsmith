import AppKit
import MeetsmithCore
import SwiftUI

/// The logo's palette: charcoal and cream, warm paper, and one forge-orange accent. Red only for recording.
enum Theme {
    private static func tone(_ light: UInt32, _ dark: UInt32) -> Color {
        func make(_ hex: UInt32) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? make(dark) : make(light) })
    }
    // Brand constants, the same in light and dark.
    static let charcoal = Color(red: 0x14 / 255, green: 0x17 / 255, blue: 0x1C / 255)
    static let cream = Color(red: 0xE9 / 255, green: 0xE4 / 255, blue: 0xDA / 255)
    static let forge = Color(red: 0xF2 / 255, green: 0x6A / 255, blue: 0x2E / 255)

    static let canvas = tone(0xF7F5F0, 0x14171C)
    static let side = tone(0xEFECE5, 0x101317)
    static let surface = tone(0xFFFEFB, 0x1C2027)
    static let raised = tone(0xEDE9E0, 0x262B33)
    static let ink = tone(0x14171C, 0xE9E4DA)
    static let muted = tone(0x5D6168, 0xA29D93)
    static let line = tone(0xE2DDD2, 0x2E333B)
    /// The one accent: icons, links, selection and the user's own voice.
    static let accent = tone(0xC4501A, 0xFF8A4C)
    /// Main buttons are a charcoal tile with cream text, like the mark; cream with charcoal in dark mode.
    static let primary = tone(0x14171C, 0xE9E4DA)
    static let onPrimary = tone(0xF7F5F0, 0x14171C)
    static let onAccent = tone(0xFFFFFF, 0x14171C)
    static let mine = tone(0xD9561C, 0xFF8A4C)
    static let record = tone(0xC4302A, 0xFF7B72)
    static let onRecord = tone(0xFFFFFF, 0x26090A)
    static let good = tone(0x2F6B4A, 0x7FCFA3)

    static let title = Font.system(size: 26, weight: .bold)
    static let heading = Font.system(size: 17, weight: .semibold)
    static let body = Font.system(size: 14)
    static let small = Font.system(size: 12)
    /// Generous corners, from the mark's rounded tile.
    static let radius: CGFloat = 14
    static let control: CGFloat = 10
}

struct FilledButton: ButtonStyle {
    var tint = Theme.primary, text = Theme.onPrimary
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize().foregroundStyle(text).padding(.horizontal, 16).frame(minHeight: 32)
            .background(tint.opacity(configuration.isPressed ? 0.82 : 1), in: .rect(cornerRadius: Theme.control)).opacity(isEnabled ? 1 : 0.45).contentShape(.rect)
    }
}

struct QuietButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize().foregroundStyle(Theme.ink).padding(.horizontal, 13).frame(minHeight: 32)
            .background(configuration.isPressed ? Theme.raised : Theme.surface, in: .rect(cornerRadius: Theme.control))
            .overlay(RoundedRectangle(cornerRadius: Theme.control).stroke(Theme.line)).opacity(isEnabled ? 1 : 0.45).contentShape(.rect)
    }
}

struct IconButton: View {
    let symbol: String, label: String
    var tint = Theme.muted
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(tint).frame(width: 30, height: 30).contentShape(.rect) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

/// Text whose direction follows its own content, whatever the direction of the screen.
struct BidiText: View {
    let text: String
    var font = Theme.body
    var color = Theme.ink
    init(_ text: String, font: Font = Theme.body, color: Color = Theme.ink) { self.text = text; self.font = font; self.color = color }
    var body: some View {
        let isLatin = HebrewText.direction(text) == .ltr
        let matchesScreen = isLatin != L10n.language.isRightToLeft
        Text(text).font(font).foregroundStyle(color).multilineTextAlignment(.leading).lineSpacing(3).writingDirection(strategy: .layoutBased)
            .environment(\.layoutDirection, isLatin ? .leftToRight : .rightToLeft)
            .frame(maxWidth: .infinity, alignment: matchesScreen ? .leading : .trailing)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One-line title: stays on the leading side whatever its language, and is cut at its own end.
struct TitleText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
}

extension String {
    /// In a right-to-left interface, keeps a line that mixes Hebrew and Latin in right-to-left order even when it opens with a Latin name.
    var rtl: String { L10n.language.isRightToLeft ? "\u{200F}" + self : self }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: Content
    var body: some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading).background(Theme.surface, in: .rect(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.line))
    }
}

/// Empty, denied and failed screens share one shape: what is the case, and what to do now.
struct StateMessage: View {
    let symbol: String, title: String, text: String
    var tint = Theme.accent
    var button: String?
    var action: () -> Void = {}
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 28)).foregroundStyle(tint).accessibilityHidden(true)
            Text(title).font(Theme.heading).foregroundStyle(Theme.ink)
            Text(text).font(Theme.body).foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: 380)
            if let button { Button(button, action: action).buttonStyle(FilledButton()).padding(.top, 4) }
        }.frame(maxWidth: .infinity).padding(.vertical, 36).padding(.horizontal, 20)
    }
}

/// A one-line strip for states that do not stop the work.
struct Strip: View {
    let symbol: String, text: String
    var tint = Theme.accent
    var button: String?
    var action: () -> Void = {}
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if let button { Button(button, action: action).buttonStyle(QuietButton()) }
        }.padding(.horizontal, 14).padding(.vertical, 9).background(Theme.raised, in: .rect(cornerRadius: Theme.control))
    }
}

/// Screen frame: title, optional tools, scrolling content at a readable width.
struct Page<Tools: View, Content: View>: View {
    let title: String
    var subtitle = ""
    var width: CGFloat = 780
    @ViewBuilder var tools: Tools
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(Theme.title).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                        if !subtitle.isEmpty { Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.muted) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    tools
                }
                content
            }.frame(maxWidth: width, alignment: .leading).padding(.horizontal, 28).padding(.vertical, 24).frame(maxWidth: .infinity)
        }.background(Theme.canvas)
    }
}

/// The product mark: a speech bubble holding sound bars, one of them forge orange. Drawn from the logo's 128-point grid.
struct Mark: View {
    var size: CGFloat = 22
    /// With the charcoal tile behind it, as in the app icon.
    var tile = true
    static let bars: [(x: CGFloat, top: CGFloat, bottom: CGFloat)] = [(44, 50, 60), (52, 42, 68), (60, 35, 75), (68, 45, 65), (76, 39, 71), (84, 49, 61)]
    var body: some View {
        Canvas { context, canvas in
            let k = canvas.width / 128
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            if tile { context.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: 128 * k, height: 128 * k), cornerRadius: 26 * k), with: .color(Theme.charcoal)) }
            var bubble = Path()
            bubble.move(to: p(26, 34)); bubble.addQuadCurve(to: p(36, 24), control: p(26, 24)); bubble.addLine(to: p(92, 24))
            bubble.addQuadCurve(to: p(102, 34), control: p(102, 24)); bubble.addLine(to: p(102, 76)); bubble.addQuadCurve(to: p(92, 86), control: p(102, 86))
            bubble.addLine(to: p(52, 86)); bubble.addLine(to: p(36, 102)); bubble.addLine(to: p(38, 86)); bubble.addLine(to: p(36, 86))
            bubble.addQuadCurve(to: p(26, 76), control: p(26, 86)); bubble.closeSubpath()
            context.fill(bubble, with: .color(tile ? Theme.cream : Theme.ink))
            for (index, bar) in Self.bars.enumerated() {
                var line = Path(); line.move(to: p(bar.x, bar.top)); line.addLine(to: p(bar.x, bar.bottom))
                context.stroke(line, with: .color(index == 2 ? Theme.forge : (tile ? Theme.charcoal : Theme.canvas)), style: StrokeStyle(lineWidth: 5 * k, lineCap: .round))
            }
        }.frame(width: size, height: size).environment(\.layoutDirection, .leftToRight).accessibilityHidden(true)
    }
}

/// The name as the logo sets it: "Meet" regular, "smith" bold.
struct Wordmark: View {
    var size: CGFloat = 19
    var body: some View {
        (Text("Meet").font(.system(size: size, weight: .regular)) + Text("smith").font(.system(size: size, weight: .bold)))
            .tracking(-0.4).foregroundStyle(Theme.ink).environment(\.layoutDirection, .leftToRight).accessibilityLabel("Meetsmith")
    }
}

struct LevelMeter: View {
    let level: Double
    var tint = Theme.accent
    var bars = 5
    var height: CGFloat = 16
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<bars, id: \.self) { index in
                let share = min(1, level * 9 * (1 - abs(Double(index) - Double(bars - 1) / 2) / Double(bars)))
                Capsule().fill(tint).frame(width: 3, height: max(3, height * share))
            }
        }.frame(height: height).accessibilityHidden(true)
    }
}

extension View {
    /// The direction and locale of the chosen interface language.
    func localized() -> some View { environment(\.layoutDirection, L10n.language.isRightToLeft ? .rightToLeft : .leftToRight).environment(\.locale, L10n.locale).tint(Theme.accent) }
    func field() -> some View {
        textFieldStyle(.plain).font(Theme.body).padding(.horizontal, 10).padding(.vertical, 8).background(Theme.surface, in: .rect(cornerRadius: Theme.control)).overlay(RoundedRectangle(cornerRadius: Theme.control).stroke(Theme.line))
    }
}
