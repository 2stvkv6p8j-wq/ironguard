import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// IronGuard design tokens - direction "Warm Sentinel" (see docs/DESIGN_SYSTEM.md).
/// Source of truth: Resources/tokens.json. Contrast pairs were checked for WCAG AA
/// (4.5:1 body, 3:1 large/UI) in both appearances.
public enum IG {
    // MARK: Color
    public enum Palette {
        static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
            #if canImport(UIKit)
            Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
            #else
            Color(hex: light)
            #endif
        }
        public static let canvas      = dyn(0xFBF7F0, 0x0E1420)   // warm paper / midnight ink
        public static let surface     = dyn(0xFFFFFF, 0x172033)
        public static let surfaceAlt  = dyn(0xF3EEE4, 0x1F2A40)
        public static let ink         = dyn(0x18202E, 0xF4F1EA)
        public static let inkMuted    = dyn(0x5B6475, 0xA9B2C3)
        public static let hairline    = dyn(0xE6DFD2, 0x2A3650)

        public static let guardTeal   = dyn(0x0E8F7E, 0x3CCFB7)   // verified protection
        public static let guardTealDeep = dyn(0x0A6B5F, 0x1E9C88) // 3D button side
        public static let indigo      = dyn(0x3D4FC4, 0x8C9BFF)   // accents, links
        public static let amber       = dyn(0xB86A00, 0xFFB547)   // gaps / needs action (text-safe shade in light)
        public static let amberFill   = dyn(0xFFE3B3, 0x4A3410)
        public static let coral       = dyn(0xC2412D, 0xFF7A66)   // failed (never used for "relapse")
        public static let gold        = dyn(0xC08A12, 0xF2C14E)   // savings, milestones
        public static let sky         = dyn(0xD8ECFF, 0x1C3350)
        public static let mint        = dyn(0xD4F4EC, 0x123A35)
        public static let foxOrange   = dyn(0xE8793A, 0xF08A4B)   // mascot fur
        public static let foxCream    = dyn(0xFFF1DD, 0xFFE7C7)
        public static let steel       = dyn(0x7C8BA6, 0x9AA9C4)   // mascot armour
    }

    public enum Status {
        public static func color(_ s: String) -> Color {
            switch s {
            case "verified", "protected": Palette.guardTeal
            case "active_unverified", "user_confirmed", "unableToVerify": Palette.indigo
            case "requires_action", "partial", "needsSetup": Palette.amber
            case "failed": Palette.coral
            default: Palette.inkMuted
            }
        }
    }

    // MARK: Type (system fonts: SF Pro Rounded for display warmth, SF Pro for text)
    public enum Font {
        public static let hero    = SwiftUI.Font.system(.largeTitle, design: .rounded).weight(.heavy)
        public static let title   = SwiftUI.Font.system(.title2, design: .rounded).weight(.bold)
        public static let headline = SwiftUI.Font.system(.headline, design: .rounded).weight(.semibold)
        public static let body    = SwiftUI.Font.body
        public static let callout = SwiftUI.Font.callout
        public static let caption = SwiftUI.Font.caption.weight(.medium)
        public static let number  = SwiftUI.Font.system(.title, design: .rounded).weight(.bold).monospacedDigit()
        public static let bigNumber = SwiftUI.Font.system(size: 44, weight: .heavy, design: .rounded).monospacedDigit()
    }

    // MARK: Spacing / radii / elevation
    public enum Space { public static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32 }
    public enum Radius { public static let chip: CGFloat = 10, card: CGFloat = 22, sheet: CGFloat = 30, button: CGFloat = 18 }
    public enum Elevation {
        public static let cardShadow = (color: Color.black.opacity(0.07), radius: CGFloat(14), y: CGFloat(6))
        public static let buttonDepth: CGFloat = 6     // tactile 3D offset
    }

    // MARK: Motion
    public enum Motion {
        public static let press = Animation.spring(response: 0.22, dampingFraction: 0.62)
        public static let settle = Animation.spring(response: 0.45, dampingFraction: 0.82)
        public static let segmentLock = Animation.spring(response: 0.5, dampingFraction: 0.7)
        public static let breathe = Animation.easeInOut(duration: 3.2).repeatForever(autoreverses: true)
        public static let segmentStagger: Double = 0.14
        public static func reduced(_ a: Animation, _ reduce: Bool) -> Animation? { reduce ? .easeOut(duration: 0.15) : a }
    }
}

#if canImport(UIKit)
extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
#endif

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Restrained haptics: only for deliberate actions and real state changes.
@MainActor public enum Haptics {
    public static func press() {
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.8)
        #endif
    }
    public static func layerLocked() {
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.6)
        #endif
    }
    public static func success() {
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
    public static func warning() {
        #if canImport(UIKit)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
    }
}
