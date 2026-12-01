import SwiftUI
import UIKit

/// Colours shared across the remote. Controls stay dark charcoal in both appearances so the buttons
/// look the same everywhere; only the surrounding background and the accent pills change.
enum Theme {
    static let background = Color(light: 0xE8E9EE, dark: 0x0E0E10)
    static let control = Color(light: 0x2B2B2E, dark: 0x2A2A2D)
    static let controlRaised = Color(light: 0x3B3B40, dark: 0x3B3B40)
    static let controlText = Color.white
    static let controlMuted = Color.white.opacity(0.6)
    static let pill = Color(light: 0xD2D5EE, dark: 0x262A4A)
    static let pillText = Color(light: 0x1F2A93, dark: 0xB8C1FF)
    static let tabTrack = Color(light: 0xD0D1D9, dark: 0x1C1C1F)
}

private extension Color {
    /// A colour that switches between two hex values with the system appearance.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
