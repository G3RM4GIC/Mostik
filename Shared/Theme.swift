import SwiftUI
import UIKit

/// Colours shared by the app and its widgets.
///
/// Blue marks the original and orange the translation. This pair stays distinguishable
/// with the common forms of colour blindness, and every value has a stronger variant
/// for the system's "Increase Contrast" setting.
enum Theme {
    static let original = dynamic(light: 0x1F4E9E, dark: 0x9CC2FF, lightHigh: 0x00307A, darkHigh: 0xCFE1FF)
    static let translation = dynamic(light: 0xA33B12, dark: 0xFFB48C, lightHigh: 0x7A2200, darkHigh: 0xFFD9C2)

    static let speakers: [Color] = [
        dynamic(light: 0x1F4E9E, dark: 0x9CC2FF, lightHigh: 0x00307A, darkHigh: 0xCFE1FF),
        dynamic(light: 0xA33B12, dark: 0xFFB48C, lightHigh: 0x7A2200, darkHigh: 0xFFD9C2),
        dynamic(light: 0x1E6B45, dark: 0x8FDDB4, lightHigh: 0x0B4A2C, darkHigh: 0xC4F2DA),
        dynamic(light: 0x7A2E8E, dark: 0xE0A8F0, lightHigh: 0x56136A, darkHigh: 0xF2D5FA),
        dynamic(light: 0x7A5B00, dark: 0xF0CE6B, lightHigh: 0x553F00, darkHigh: 0xFBE7AE),
        dynamic(light: 0x0B6570, dark: 0x86DAE4, lightHigh: 0x00454E, darkHigh: 0xC2F1F6)
    ]

    static func speaker(_ index: Int) -> Color {
        speakers[((index % speakers.count) + speakers.count) % speakers.count]
    }

    private static func dynamic(light: UInt32, dark: UInt32, lightHigh: UInt32, darkHigh: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let isHigh = traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark {
                return UIColor(rgb: isHigh ? darkHigh : dark)
            }
            return UIColor(rgb: isHigh ? lightHigh : light)
        })
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}
