import SwiftUI

// MARK: - Signature 3D LOCK button

/// The one dominant action. A tactile "pressable" slab: the face sits on a darker side
/// that shows when raised and disappears on press (depth = IG.Elevation.buttonDepth).
public struct LockButton: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey?
    let enabled: Bool
    let action: () -> Void
    @State private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil, enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title; self.subtitle = subtitle; self.enabled = enabled; self.action = action
    }

    public var body: some View {
        let depth = IG.Elevation.buttonDepth
        let face = enabled ? IG.Palette.guardTeal : IG.Palette.inkMuted.opacity(0.4)
        let side = enabled ? IG.Palette.guardTealDeep : IG.Palette.inkMuted.opacity(0.6)
        ZStack {
            RoundedRectangle(cornerRadius: IG.Radius.button + 6, style: .continuous).fill(side).offset(y: depth)
            RoundedRectangle(cornerRadius: IG.Radius.button + 6, style: .continuous).fill(face)
                .overlay(
                    HStack(spacing: IG.Space.m) {
                        IGIcon.lock.view(size: 30, color: .white)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(IG.Font.title).foregroundStyle(.white)
                            if let subtitle { Text(subtitle).font(IG.Font.callout).foregroundStyle(.white.opacity(0.9)) }
                        }
                        Spacer(minLength: 0)
                    }.padding(.horizontal, IG.Space.xl)
                )
                .overlay(alignment: .top) {
                    RoundedRectangle(cornerRadius: IG.Radius.button + 6, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center))
                        .allowsHitTesting(false)
                }
                .offset(y: pressed ? depth : 0)
        }
        .frame(minHeight: 84)
        .padding(.bottom, depth)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if enabled && !pressed { withAnimation(IG.Motion.reduced(IG.Motion.press, reduceMotion)) { pressed = true } } }
            .onEnded { v in
                withAnimation(IG.Motion.reduced(IG.Motion.press, reduceMotion)) { pressed = false }
                if enabled && abs(v.translation.height) < 40 && abs(v.translation.width) < 40 { Haptics.press(); action() }
            })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { action() } }
        .opacity(enabled ? 1 : 0.7)
    }
}

/// Secondary "chunky" button used across the app (same tactile language, smaller).
public struct ChunkyButtonStyle: ButtonStyle {
    var color: Color
    var foreground: Color
    public init(color: Color = IG.Palette.indigo, foreground: Color = .white) { self.color = color; self.foreground = foreground }
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(IG.Font.headline)
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(RoundedRectangle(cornerRadius: IG.Radius.button, style: .continuous).fill(color))
            .background(RoundedRectangle(cornerRadius: IG.Radius.button, style: .continuous).fill(color.opacity(0.55)).offset(y: configuration.isPressed ? 0 : 4))
            .offset(y: configuration.isPressed ? 4 : 0)
            .animation(IG.Motion.press, value: configuration.isPressed)
    }
}

// MARK: - Layered shield (one segment per protection layer)

public struct ShieldRings: View {
    public struct Segment: Identifiable, Equatable {
        public let id: String
        public let color: Color
        public let engaged: Bool
        public init(id: String, color: Color, engaged: Bool) { self.id = id; self.color = color; self.engaged = engaged }
    }
    let segments: [Segment]
    let breathing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    public init(segments: [Segment], breathing: Bool) { self.segments = segments; self.breathing = breathing }

    public var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                ForEach(Array(segments.enumerated()), id: \.element.id) { i, seg in
                    let n = Double(max(segments.count, 1))
                    let gap = 0.018
                    Circle()
                        .trim(from: Double(i) / n + gap, to: Double(i + 1) / n - gap)
                        .stroke(seg.engaged ? seg.color : IG.Palette.hairline,
                                style: StrokeStyle(lineWidth: s * 0.07, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .scaleEffect(seg.engaged ? 1 : 0.94)
                        .animation(IG.Motion.reduced(IG.Motion.segmentLock, reduceMotion)?.delay(Double(i) * IG.Motion.segmentStagger), value: seg.engaged)
                }
                Circle()
                    .fill(RadialGradient(colors: [IG.Palette.mint, IG.Palette.canvas.opacity(0)], center: .center, startRadius: 0, endRadius: s * 0.5))
                    .padding(s * 0.12)
                    .scaleEffect(pulse ? 1.04 : 0.98)
                    .opacity(breathing ? 1 : 0)
            }
            .frame(width: s, height: s)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { if breathing && !reduceMotion { withAnimation(IG.Motion.breathe) { pulse = true } } }
        .accessibilityHidden(true)
    }
}

// MARK: - Progress ring (savings / milestones)

public struct ProgressRing: View {
    let progress: Double   // 0...1
    let lineWidth: CGFloat
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0.0

    public init(progress: Double, lineWidth: CGFloat = 12, color: Color = IG.Palette.gold) {
        self.progress = min(max(progress, 0), 1); self.lineWidth = lineWidth; self.color = color
    }

    public var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.18), lineWidth: lineWidth)
            Circle().trim(from: 0, to: shown).stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .onAppear { withAnimation(IG.Motion.reduced(.spring(response: 0.9, dampingFraction: 0.85), reduceMotion)) { shown = progress } }
        .onChange(of: progress) { _, new in withAnimation(IG.Motion.reduced(IG.Motion.settle, reduceMotion)) { shown = new } }
        .accessibilityElement()
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }
}

// MARK: - Cards, tiles, pills

public struct IGCard<Content: View>: View {
    let content: Content
    let tint: Color?
    public init(tint: Color? = nil, @ViewBuilder content: () -> Content) { self.tint = tint; self.content = content() }
    public var body: some View {
        content
            .padding(IG.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: IG.Radius.card, style: .continuous).fill(tint ?? IG.Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: IG.Radius.card, style: .continuous).strokeBorder(IG.Palette.hairline, lineWidth: 1))
            .shadow(color: IG.Elevation.cardShadow.color, radius: IG.Elevation.cardShadow.radius, y: IG.Elevation.cardShadow.y)
    }
}

public struct StatTile: View {
    let icon: IGIcon
    let value: Text
    let label: LocalizedStringKey
    let tint: Color
    public init(icon: IGIcon, value: Text, label: LocalizedStringKey, tint: Color) { self.icon = icon; self.value = value; self.label = label; self.tint = tint }
    public var body: some View {
        VStack(alignment: .leading, spacing: IG.Space.s) {
            icon.view(size: 22, color: tint)
            value.font(IG.Font.number).foregroundStyle(IG.Palette.ink).minimumScaleFactor(0.6).lineLimit(1)
            Text(label).font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
        }
        .padding(IG.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: IG.Radius.card, style: .continuous).fill(tint.opacity(0.1)))
        .accessibilityElement(children: .combine)
    }
}

/// Status pill. Always pairs colour with an icon and words (never colour alone).
public struct StatusPill: View {
    public enum Kind: String { case verified, active, confirmed, action, failed, unsupported, unknown }
    let kind: Kind
    let text: LocalizedStringKey
    public init(_ kind: Kind, _ text: LocalizedStringKey) { self.kind = kind; self.text = text }
    var color: Color {
        switch kind {
        case .verified: IG.Palette.guardTeal
        case .active, .confirmed: IG.Palette.indigo
        case .action: IG.Palette.amber
        case .failed: IG.Palette.coral
        case .unsupported, .unknown: IG.Palette.inkMuted
        }
    }
    var icon: IGIcon {
        switch kind {
        case .verified: .checkShield
        case .active: .pulse
        case .confirmed: .handCheck
        case .action: .wrench
        case .failed: .alert
        case .unsupported: .slash
        case .unknown: .question
        }
    }
    public var body: some View {
        HStack(spacing: 6) { icon.view(size: 14, color: color); Text(text).font(IG.Font.caption) }
            .foregroundStyle(color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(color.opacity(0.12)))
    }
}

public struct EmptyStateView: View {
    let mood: FerroMascot.Mood
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let actionTitle: LocalizedStringKey?
    let action: (() -> Void)?
    public init(mood: FerroMascot.Mood, title: LocalizedStringKey, message: LocalizedStringKey,
                actionTitle: LocalizedStringKey? = nil, action: (() -> Void)? = nil) {
        self.mood = mood; self.title = title; self.message = message; self.actionTitle = actionTitle; self.action = action
    }
    public var body: some View {
        VStack(spacing: IG.Space.l) {
            FerroMascot(mood: mood, size: 120)
            Text(title).font(IG.Font.title).multilineTextAlignment(.center)
            Text(message).font(IG.Font.body).foregroundStyle(IG.Palette.inkMuted).multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(ChunkyButtonStyle()).padding(.horizontal, IG.Space.xl)
            }
        }
        .padding(IG.Space.xl)
    }
}

/// Skeleton shimmer used while real data loads (never fake numbers).
public struct Skeleton: View {
    @State private var phase: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let height: CGFloat
    public init(height: CGFloat = 16) { self.height = height }
    public var body: some View {
        RoundedRectangle(cornerRadius: 8).fill(IG.Palette.surfaceAlt)
            .overlay(GeometryReader { g in
                LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: g.size.width * 0.5).offset(x: phase * g.size.width)
            }.clipped())
            .frame(height: height)
            .onAppear { if !reduceMotion { withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1.5 } } }
            .accessibilityLabel(Text("loading", bundle: .module))
    }
}

/// Milestone celebration: shield-shaped medal that "stamps" in once. Deterministic, no confetti lottery.
public struct MilestoneMedal: View {
    let icon: IGIcon
    let title: LocalizedStringKey
    @State private var stamped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init(icon: IGIcon, title: LocalizedStringKey) { self.icon = icon; self.title = title }
    public var body: some View {
        VStack(spacing: IG.Space.m) {
            ZStack {
                IGShieldShape().fill(IG.Palette.gold).frame(width: 96, height: 110)
                IGShieldShape().fill(IG.Palette.foxCream).frame(width: 80, height: 92)
                icon.view(size: 40, color: IG.Palette.gold)
            }
            .scaleEffect(stamped ? 1 : 1.6).opacity(stamped ? 1 : 0).rotationEffect(.degrees(stamped ? 0 : -12))
            Text(title).font(IG.Font.headline).multilineTextAlignment(.center)
        }
        .onAppear {
            withAnimation(IG.Motion.reduced(.spring(response: 0.42, dampingFraction: 0.55), reduceMotion)) { stamped = true }
            Haptics.success()
        }
    }
}
