import SwiftUI
import UIKit

/// Cream paper by day, navy by night, and the icon's six petal colours for
/// everything else.
enum Theme {
    static let paper = dynamic(light: (0.961, 0.929, 0.859), dark: (0.075, 0.114, 0.267))
    static let raised = dynamic(light: (1.0, 0.980, 0.941), dark: (0.106, 0.153, 0.325))
    static let ink = dynamic(light: (0.180, 0.122, 0.180), dark: (0.949, 0.925, 0.894))
    static let muted = dynamic(light: (0.420, 0.353, 0.388), dark: (0.682, 0.702, 0.800))
    static let line = dynamic(light: (0.890, 0.839, 0.749), dark: (0.173, 0.227, 0.431))
    static let idle = dynamic(light: (0.706, 0.663, 0.627), dark: (0.369, 0.404, 0.533))
    static let danger = dynamic(light: (0.698, 0.227, 0.165), dark: (0.941, 0.478, 0.420))
    /// Text on the ink-coloured hero card, which flips with the theme.
    static let onInk = dynamic(light: (1.0, 0.980, 0.941), dark: (0.180, 0.122, 0.180))
    static let onInkMuted = dynamic(light: (0.851, 0.800, 0.827), dark: (0.420, 0.353, 0.388))

    static func color(for kind: MediaKind) -> Color {
        switch kind {
        case .comic: dynamic(light: (0.867, 0.353, 0.275), dark: (0.925, 0.447, 0.384))
        case .film: dynamic(light: (0.886, 0.486, 0.275), dark: (0.941, 0.569, 0.369))
        case .podcast: dynamic(light: (0.753, 0.627, 0.165), dark: (0.851, 0.722, 0.259))
        case .game: dynamic(light: (0.133, 0.588, 0.510), dark: (0.239, 0.702, 0.616))
        case .tv: dynamic(light: (0.341, 0.412, 0.780), dark: (0.514, 0.580, 0.918))
        case .book: dynamic(light: (0.624, 0.459, 0.780), dark: (0.718, 0.588, 0.871))
        case .music: dynamic(light: (0.835, 0.384, 0.580), dark: (0.906, 0.506, 0.678))
        case .other: dynamic(light: (0.584, 0.533, 0.475), dark: (0.702, 0.655, 0.600))
        }
    }

    /// Text and icons on a solid fill of a medium's colour, at 4.5:1 or
    /// better: white on TV blue in light mode, a deep ink everywhere else.
    static func onColor(for kind: MediaKind) -> Color {
        let deepInk: (CGFloat, CGFloat, CGFloat) = (0.100, 0.060, 0.100)
        let white: (CGFloat, CGFloat, CGFloat) = (1, 1, 1)
        switch kind {
        case .tv: return dynamic(light: white, dark: deepInk)
        case .book, .comic, .film, .podcast, .game, .music, .other: return dynamic(light: deepInk, dark: deepInk)
        }
    }

    /// Nonisolated on purpose: SwiftUI resolves colours on its render thread
    /// during animations, and a main-actor closure here traps.
    nonisolated private static func dynamic(
        light: (CGFloat, CGFloat, CGFloat),
        dark: (CGFloat, CGFloat, CGFloat)
    ) -> Color {
        Color(uiColor: UIColor { @Sendable traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: value.0, green: value.1, blue: value.2, alpha: 1)
        })
    }
}

extension MediaKind {
    var color: Color { Theme.color(for: self) }
    /// Text and icons on a solid fill of this medium's colour.
    var onColor: Color { Theme.onColor(for: self) }
}

struct PaperBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(Theme.paper.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
    }
}

extension View {
    func paperBackground() -> some View { modifier(PaperBackground()) }
}

/// Section labels: a short bold line, no shouting capitals.
struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

nonisolated extension Decimal {
    /// "S$1.38", using the home currency.
    func money(code: String = "SGD") -> String {
        formatted(.currency(code: code).presentation(.narrow).precision(.fractionLength(2)))
    }
}

nonisolated extension Double {
    /// "45 min", "2h", "9h 30m". Rounded to the nearest 5 minutes past an hour.
    var hoursLabel: String {
        let total = Int(max(0, self).rounded())
        if total < 60 { return "\(total) min" }
        let rounded = Int((Double(total) / 5).rounded()) * 5
        let hours = rounded / 60
        let minutes = rounded % 60
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
    }

    /// The same, with a "~" in front when the hours are mostly guesses.
    func hoursLabel(guessed: Bool) -> String {
        (guessed ? "~" : "") + hoursLabel
    }
}
