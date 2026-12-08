import DesignSystem
import IGCore
import ProtectionCore
import RecoveryCore
import SwiftUI

// Small view helpers shared by all features.

extension ProtectionLayer {
    var titleKey: LocalizedStringKey { LocalizedStringKey("layer.\(rawValue).title") }
    var bodyKey: LocalizedStringKey { LocalizedStringKey("layer.\(rawValue).body") }
    var limitKey: LocalizedStringKey { LocalizedStringKey("layer.\(rawValue).limit") }
    var icon: IGIcon {
        switch self {
        case .urlFilter: .globe
        case .dns: .dns
        case .screenTimeApps: .appGrid
        case .screenTimeWeb: .safari
        case .safari: .safari
        case .installRestriction: .plus
        case .removalRestriction: .lock
        case .guardian: .people
        case .financialChecklist: .card
        }
    }
    var color: Color {
        switch self {
        case .dns, .urlFilter: IG.Palette.guardTeal
        case .safari, .screenTimeWeb: IG.Palette.indigo
        case .screenTimeApps, .installRestriction, .removalRestriction: IG.Palette.foxOrange
        case .guardian: IG.Palette.gold
        case .financialChecklist: IG.Palette.amber
        }
    }
}

extension LayerHealth {
    var pill: StatusPill.Kind {
        switch self {
        case .verified: .verified
        case .activeUnverified: .active
        case .userConfirmed: .confirmed
        case .requiresAction: .action
        case .failed: .failed
        case .unsupported: .unsupported
        case .unknown, .notSelected: .unknown
        }
    }
    var key: LocalizedStringKey { LocalizedStringKey("health.\(rawValue)") }
}

extension OverallStatus {
    var key: LocalizedStringKey { LocalizedStringKey("status.\(rawValue)") }
    var explainKey: LocalizedStringKey { LocalizedStringKey("status.\(rawValue).explain") }
    var color: Color { IG.Status.color(rawValue) }
}

extension MascotMessage.Mood {
    var ferro: FerroMascot.Mood {
        switch self {
        case .welcome: .welcome
        case .proud: .protected
        case .calm: .calm
        case .concerned: .concerned
        case .celebrating: .celebrating
        case .resting: .resting
        }
    }
}

func money(_ minor: Int, _ currency: String, sign: Bool = false) -> String {
    Money(minorUnits: minor, currency: currency).formatted(showSign: sign)
}

/// Editable amount without grouping separators, in the current locale (round-trips with Money.parse).
func plainAmount(_ minor: Int, _ currency: String) -> String {
    let digits = Money.fractionDigits(currency)
    var v = Decimal(minor)
    for _ in 0..<digits { v /= 10 }
    return v.formatted(.number.grouping(.never).precision(.fractionLength(digits)))
}

/// "3 d 4 h" style remaining time, localized via DateComponentsFormatter.
func remainingText(_ seconds: TimeInterval) -> String {
    let f = DateComponentsFormatter()
    f.allowedUnits = seconds >= 86_400 ? [.day, .hour] : [.hour, .minute]
    f.unitsStyle = .abbreviated
    f.maximumUnitCount = 2
    return f.string(from: max(0, seconds)) ?? ""
}

struct SectionTitle: View {
    let key: LocalizedStringKey
    init(_ key: LocalizedStringKey) { self.key = key }
    var body: some View {
        Text(key).font(IG.Font.headline).foregroundStyle(IG.Palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, IG.Space.s)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SpeechBubble: View {
    let mood: FerroMascot.Mood
    let text: LocalizedStringKey
    var body: some View {
        HStack(alignment: .bottom, spacing: IG.Space.s) {
            FerroMascot(mood: mood, size: 72)
            Text(text)
                .font(IG.Font.callout)
                .padding(IG.Space.m)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(IG.Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(IG.Palette.hairline))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

struct ScreenBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).background(IG.Palette.canvas.ignoresSafeArea())
    }
}
extension View { func igBackground() -> some View { modifier(ScreenBackground()) } }
