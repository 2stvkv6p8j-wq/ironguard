import SwiftUI

/// "Ferro" - IronGuard's original mascot: a small, rounded fox-like sentinel with a steel
/// brow guard and a keyhole shield. Drawn procedurally (no bitmap) on a 200x200 grid;
/// the same geometry is exported as SVG in design/mascot/ferro.svg.
/// Moods are tied to REAL state by callers (see MascotMessage.pick) - never decoration.
public struct FerroMascot: View {
    public enum Mood: String, CaseIterable, Sendable {
        case welcome, preparing, activating, protected, celebrating, concerned, calm, resting
    }

    let mood: Mood
    let size: CGFloat
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breath = false

    public init(mood: Mood, size: CGFloat = 160, animated: Bool = true) {
        self.mood = mood; self.size = size; self.animated = animated
    }

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 4.2)) { timeline in
            let blink = animated && !reduceMotion && Int(timeline.date.timeIntervalSince1970 / 4.2) % 2 == 0
            Canvas { ctx, sz in
                ctx.scaleBy(x: sz.width / 200, y: sz.height / 200)
                FerroDrawing.draw(in: &ctx, mood: mood, blink: blink)
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(breath ? 1.025 : 1.0, anchor: .bottom)
        .animation(animated && !reduceMotion ? IG.Motion.breathe : nil, value: breath)
        .onAppear { if animated && !reduceMotion { breath = true } }
        .accessibilityElement()
        .accessibilityLabel(Text("mascot.a11y.\(mood.rawValue)", bundle: .module))
    }
}

enum FerroDrawing {
    static func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
    }

    static func shieldPath(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: x + w / 2, y: y))
        p.addQuadCurve(to: CGPoint(x: x + w, y: y + h * 0.18), control: CGPoint(x: x + w * 0.8, y: y + h * 0.02))
        p.addLine(to: CGPoint(x: x + w, y: y + h * 0.45))
        p.addQuadCurve(to: CGPoint(x: x + w / 2, y: y + h), control: CGPoint(x: x + w, y: y + h * 0.85))
        p.addQuadCurve(to: CGPoint(x: x, y: y + h * 0.45), control: CGPoint(x: x, y: y + h * 0.85))
        p.addLine(to: CGPoint(x: x, y: y + h * 0.18))
        p.addQuadCurve(to: CGPoint(x: x + w / 2, y: y), control: CGPoint(x: x + w * 0.2, y: y + h * 0.02))
        p.closeSubpath()
        return p
    }

    static func ear(left: Bool) -> (outer: Path, inner: Path) {
        let s: CGFloat = left ? 1 : -1
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: 100 + s * (x - 100), y: y) }
        var o = Path()
        o.move(to: pt(50, 58)); o.addQuadCurve(to: pt(60, 10), control: pt(44, 26))
        o.addQuadCurve(to: pt(90, 40), control: pt(78, 18)); o.closeSubpath()
        var i = Path()
        i.move(to: pt(58, 50)); i.addQuadCurve(to: pt(63, 22), control: pt(55, 32))
        i.addQuadCurve(to: pt(82, 42), control: pt(74, 28)); i.closeSubpath()
        return (o, i)
    }

    static func draw(in ctx: inout GraphicsContext, mood: FerroMascot.Mood, blink: Bool) {
        let P = IG.Palette.self
        let ink = GraphicsContext.Shading.color(P.ink)
        // ground shadow
        ctx.fill(ellipse(100, 192, 58, 6), with: .color(.black.opacity(0.08)))
        // tail
        var tail = Path()
        tail.move(to: CGPoint(x: 138, y: 160))
        tail.addQuadCurve(to: CGPoint(x: 186, y: 112), control: CGPoint(x: 182, y: 158))
        tail.addQuadCurve(to: CGPoint(x: 150, y: 176), control: CGPoint(x: 196, y: 168))
        tail.closeSubpath()
        ctx.fill(tail, with: .color(P.foxOrange))
        ctx.fill(ellipse(184, 118, 8, 10), with: .color(P.foxCream))
        // body + belly + paws
        ctx.fill(ellipse(100, 146, 50, 44), with: .color(P.foxOrange))
        ctx.fill(ellipse(100, 154, 29, 28), with: .color(P.foxCream))
        ctx.fill(ellipse(80, 184, 13, 8), with: .color(P.foxCream))
        ctx.fill(ellipse(120, 184, 13, 8), with: .color(P.foxCream))
        // ears (tilt down when concerned)
        for left in [true, false] {
            var e = ear(left: left)
            if mood == .concerned || mood == .resting {
                let t = CGAffineTransform(translationX: 100, y: 50).rotated(by: (left ? -1 : 1) * 0.18).translatedBy(x: -100, y: -50)
                e = (e.outer.applying(t), e.inner.applying(t))
            }
            ctx.fill(e.outer, with: .color(P.foxOrange))
            ctx.fill(e.inner, with: .color(P.foxCream))
        }
        // head + muzzle
        ctx.fill(ellipse(100, 84, 58, 50), with: .color(P.foxOrange))
        ctx.fill(ellipse(100, 104, 36, 25), with: .color(P.foxCream))
        // steel brow guard with shield emblem
        var guardBand = Path()
        guardBand.move(to: CGPoint(x: 56, y: 62))
        guardBand.addQuadCurve(to: CGPoint(x: 144, y: 62), control: CGPoint(x: 100, y: 24))
        guardBand.addLine(to: CGPoint(x: 141, y: 72))
        guardBand.addQuadCurve(to: CGPoint(x: 59, y: 72), control: CGPoint(x: 100, y: 40))
        guardBand.closeSubpath()
        ctx.fill(guardBand, with: .color(P.steel))
        ctx.fill(shieldPath(x: 93, y: 40, w: 14, h: 16), with: .color(P.guardTeal))
        // eyes
        let closed = blink || mood == .calm || mood == .resting
        let happy = mood == .protected || mood == .celebrating
        for cx in [CGFloat(80), 120] {
            if happy {
                var arc = Path()
                arc.move(to: CGPoint(x: cx - 10, y: 88)); arc.addQuadCurve(to: CGPoint(x: cx + 10, y: 88), control: CGPoint(x: cx, y: 74))
                ctx.stroke(arc, with: ink, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
            } else if closed {
                var lid = Path()
                lid.move(to: CGPoint(x: cx - 9, y: 86)); lid.addQuadCurve(to: CGPoint(x: cx + 9, y: 86), control: CGPoint(x: cx, y: 93))
                ctx.stroke(lid, with: ink, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            } else {
                ctx.fill(ellipse(cx, 85, 11, 13), with: .color(.white))
                let look: CGFloat = mood == .preparing ? -3 : 0
                ctx.fill(ellipse(cx + 1.5, 87 + look, 6.8, 7.6), with: ink)
                ctx.fill(ellipse(cx + 4, 83 + look, 2.4, 2.4), with: .color(.white))
            }
        }
        // brows
        if mood == .concerned || mood == .activating {
            for (cx, dir) in [(CGFloat(80), CGFloat(1)), (120, -1)] {
                var b = Path()
                let tilt: CGFloat = mood == .concerned ? -4 : 4
                b.move(to: CGPoint(x: cx - 9, y: 70 + dir * tilt * -0.5)); b.addLine(to: CGPoint(x: cx + 9, y: 70 + dir * tilt * 0.5))
                ctx.stroke(b, with: ink, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            }
        }
        // nose
        var nose = Path()
        nose.move(to: CGPoint(x: 94, y: 99)); nose.addQuadCurve(to: CGPoint(x: 106, y: 99), control: CGPoint(x: 100, y: 95))
        nose.addQuadCurve(to: CGPoint(x: 94, y: 99), control: CGPoint(x: 100, y: 108))
        ctx.fill(nose, with: ink)
        // mouth
        var mouth = Path()
        switch mood {
        case .celebrating:
            mouth.move(to: CGPoint(x: 90, y: 110)); mouth.addQuadCurve(to: CGPoint(x: 110, y: 110), control: CGPoint(x: 100, y: 126))
            mouth.closeSubpath()
            ctx.fill(mouth, with: .color(P.coral))
        case .concerned:
            mouth.move(to: CGPoint(x: 93, y: 116)); mouth.addQuadCurve(to: CGPoint(x: 107, y: 116), control: CGPoint(x: 100, y: 110))
            ctx.stroke(mouth, with: ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
        case .preparing:
            ctx.fill(ellipse(100, 114, 3.5, 4), with: ink)
        default:
            mouth.move(to: CGPoint(x: 91, y: 110)); mouth.addQuadCurve(to: CGPoint(x: 100, y: 116), control: CGPoint(x: 95, y: 116))
            mouth.addQuadCurve(to: CGPoint(x: 109, y: 110), control: CGPoint(x: 105, y: 116))
            ctx.stroke(mouth, with: ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
        // cheeks
        if happy || mood == .welcome {
            ctx.fill(ellipse(66, 102, 7, 4.5), with: .color(P.coral.opacity(0.35)))
            ctx.fill(ellipse(134, 102, 7, 4.5), with: .color(P.coral.opacity(0.35)))
        }
        // keyhole shield (raised while activating)
        let sy: CGFloat = mood == .activating ? 112 : 128
        let shield = shieldPath(x: 132, y: sy, w: 40, h: 46)
        ctx.fill(shield, with: .color(P.guardTealDeep))
        ctx.fill(shieldPath(x: 136, y: sy + 4, w: 32, h: 37), with: .color(P.guardTeal))
        ctx.fill(ellipse(152, sy + 18, 4.5, 4.5), with: .color(P.foxCream))
        var slot = Path(); slot.addRoundedRect(in: CGRect(x: 150.3, y: sy + 20, width: 3.4, height: 10), cornerSize: CGSize(width: 1.5, height: 1.5))
        ctx.fill(slot, with: .color(P.foxCream))
        // resting "z" marks and celebration sparkles (fixed positions: deterministic, not random)
        if mood == .resting {
            ctx.draw(Text("z").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(P.inkMuted), at: CGPoint(x: 150, y: 34))
            ctx.draw(Text("z").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(P.inkMuted), at: CGPoint(x: 162, y: 22))
        }
        if mood == .celebrating {
            for (x, y, r) in [(CGFloat(30), CGFloat(40), CGFloat(5)), (170, 30, 4), (24, 120, 3.5), (182, 80, 3)] {
                var star = Path()
                star.move(to: CGPoint(x: x, y: y - r * 2)); star.addLine(to: CGPoint(x: x + r * 0.5, y: y - r * 0.5))
                star.addLine(to: CGPoint(x: x + r * 2, y: y)); star.addLine(to: CGPoint(x: x + r * 0.5, y: y + r * 0.5))
                star.addLine(to: CGPoint(x: x, y: y + r * 2)); star.addLine(to: CGPoint(x: x - r * 0.5, y: y + r * 0.5))
                star.addLine(to: CGPoint(x: x - r * 2, y: y)); star.addLine(to: CGPoint(x: x - r * 0.5, y: y - r * 0.5))
                star.closeSubpath()
                ctx.fill(star, with: .color(P.gold))
            }
        }
    }
}

#Preview("All moods") {
    ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))]) {
            ForEach(FerroMascot.Mood.allCases, id: \.self) { m in
                VStack { FerroMascot(mood: m, size: 130); Text(m.rawValue).font(IG.Font.caption) }
            }
        }.padding()
    }.background(IG.Palette.canvas)
}
