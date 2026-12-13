import UIKit

/// Colors and metrics modelled on the system Japanese Kana keyboard.
/// The keyboard background itself is left clear so the system keyboard backdrop shows through.
struct KeyboardTheme {
    let isDark: Bool

    init(_ traits: UITraitCollection, appearance: UIKeyboardAppearance? = nil) {
        isDark = appearance == .dark || traits.userInterfaceStyle == .dark
    }

    /// Every key, character or function, like the system keyboard.
    var key: UIColor {
        isDark ? UIColor(white: 0.27, alpha: 1) : UIColor(red: 0.69, green: 0.71, blue: 0.75, alpha: 1)
    }

    /// The key under the finger, while pressed or flicked.
    var keyPressed: UIColor {
        isDark ? UIColor(white: 0.42, alpha: 1) : .white
    }

    /// Buttons outside the key grid (the recording panel).
    var functionKey: UIColor { key }

    var label: UIColor { isDark ? .white : .black }
    var secondaryLabel: UIColor { isDark ? UIColor(white: 0.75, alpha: 1) : UIColor(white: 0.35, alpha: 1) }
    var keyShadow: UIColor { isDark ? UIColor.black.withAlphaComponent(0.35) : UIColor(red: 0.53, green: 0.54, blue: 0.56, alpha: 0.6) }
    var accent: UIColor { .systemBlue }
    var recording: UIColor { UIColor(red: 1.0, green: 0.27, blue: 0.23, alpha: 1) }

    var candidateText: UIColor { label }
    var candidateSelected: UIColor { isDark ? UIColor(white: 1, alpha: 0.18) : UIColor(white: 0, alpha: 0.08) }

    /// Layout metrics for the 5×4 grid, measured from the system Kana keyboard on iPhone 16
    /// (iOS 27): five equal 76.7 pt columns, 54 pt rows starting 7 pt below a 45 pt bar.
    struct Metrics {
        let sideInset: CGFloat
        let topInset: CGFloat
        let bottomInset: CGFloat
        /// Visible gap between keys; each cell's touch area includes half of it.
        let horizontalGap: CGFloat
        let verticalGap: CGFloat
        let cornerRadius: CGFloat
        let characterFont: UIFont
        let alphabetFont: UIFont
        let functionFont: UIFont
        let candidateBarHeight: CGFloat
        let keyAreaHeight: CGFloat

        /// Portrait sizes put the top edge where the system kana keyboard's is: iOS adds about
        /// 15 pt of its own padding above a third-party keyboard and 14 pt below, so the bar and
        /// the insets are smaller than the system keyboard's to end up at the same height
        /// (measured on iPhone 16, iOS 26).
        static func make(for traits: UITraitCollection, width: CGFloat) -> Metrics {
            let landscape = traits.verticalSizeClass == .compact
            // iPad (regular in both directions) has a wider, taller system keyboard.
            if traits.userInterfaceIdiom == .pad {
                return Metrics(
                    sideInset: 6,
                    topInset: 4,
                    bottomInset: 4,
                    horizontalGap: 8,
                    verticalGap: 10,
                    cornerRadius: 9,
                    characterFont: .systemFont(ofSize: 26, weight: .regular),
                    alphabetFont: .systemFont(ofSize: 20, weight: .regular),
                    functionFont: .systemFont(ofSize: 18, weight: .regular),
                    candidateBarHeight: 44,
                    keyAreaHeight: 280
                )
            }
            return Metrics(
                sideInset: landscape ? 4 : 4.7,
                topInset: landscape ? 4 : 2,
                bottomInset: landscape ? 4 : 0,
                horizontalGap: 6,
                verticalGap: landscape ? 6 : 8,
                cornerRadius: landscape ? 7 : 8.5,
                characterFont: .systemFont(ofSize: landscape ? 20 : 23, weight: .regular),
                alphabetFont: .systemFont(ofSize: landscape ? 16 : 18, weight: .regular),
                functionFont: .systemFont(ofSize: landscape ? 14 : 16, weight: .regular),
                candidateBarHeight: landscape ? 36 : 32,
                keyAreaHeight: landscape ? 168 : 212
            )
        }
    }
}
