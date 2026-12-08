import SwiftUI

/// Shield silhouette shared by the medal, the app icon and the mascot's shield.
public struct IGShieldShape: Shape {
    public init() {}
    public func path(in r: CGRect) -> Path {
        FerroDrawing.shieldPath(x: r.minX, y: r.minY, w: r.width, h: r.height)
    }
}

/// IronGuard's own icon set: drawn on a 24x24 grid with 2pt rounded strokes so icons share
/// one visual weight. (SF Symbols remain fine for system chrome such as tab bars.)
public enum IGIcon: String, CaseIterable, Sendable {
    case lock, unlockClock, checkShield, pulse, handCheck, wrench, alert, slash, question
    case globe, dns, appGrid, safari, people, piggy, flag, flame, calendar, leaf, backup, key, card, bell, sparkle, chart, plus, minus

    public func view(size: CGFloat, color: Color) -> some View {
        IGIconShape(icon: self)
            .stroke(color, style: StrokeStyle(lineWidth: max(1.5, size / 12), lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct IGIconShape: Shape {
    let icon: IGIcon
    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: rect.minX + x * k, y: rect.minY + y * k, width: w * k, height: h * k) }
        var path = Path()
        func line(_ pts: [(CGFloat, CGFloat)]) { path.addLines(pts.map { p($0.0, $0.1) }) }
        func shield() { path.addPath(FerroDrawing.shieldPath(x: rect.minX + 4 * k, y: rect.minY + 2 * k, w: 16 * k, h: 20 * k)) }

        switch icon {
        case .lock:
            path.addRoundedRect(in: r(5, 10, 14, 11), cornerSize: CGSize(width: 3 * k, height: 3 * k))
            path.move(to: p(8, 10)); path.addLine(to: p(8, 7))
            path.addArc(center: p(12, 7), radius: 4 * k, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            path.addLine(to: p(16, 10))
            path.move(to: p(12, 14.5)); path.addLine(to: p(12, 16.5))
        case .unlockClock:
            path.addEllipse(in: r(3, 3, 18, 18)); line([(12, 7), (12, 12), (15.5, 14)])
        case .checkShield:
            shield(); line([(8.5, 12), (11, 14.5), (15.5, 9.5)])
        case .pulse:
            line([(2, 12), (7, 12), (9.5, 6), (13.5, 18), (16, 12), (22, 12)])
        case .handCheck:
            path.addEllipse(in: r(3, 3, 18, 18)); line([(8, 12.5), (11, 15.5), (16.5, 9)])
        case .wrench:
            path.addEllipse(in: r(13, 3, 8, 8)); line([(14.5, 9.5), (4, 20)])
        case .alert:
            line([(12, 3), (22, 20), (2, 20), (12, 3)]); line([(12, 9), (12, 14)]); path.addEllipse(in: r(11.4, 16.6, 1.2, 1.2))
        case .slash:
            path.addEllipse(in: r(3, 3, 18, 18)); line([(6, 18), (18, 6)])
        case .question:
            path.addEllipse(in: r(3, 3, 18, 18))
            path.move(to: p(9.5, 9.5)); path.addQuadCurve(to: p(12, 7), control: p(9.5, 7))
            path.addQuadCurve(to: p(12, 13.5), control: p(15.5, 9))
            path.addEllipse(in: r(11.4, 16.2, 1.2, 1.2))
        case .globe:
            path.addEllipse(in: r(3, 3, 18, 18)); path.addEllipse(in: r(8, 3, 8, 18)); line([(3, 12), (21, 12)])
        case .dns:
            path.addRoundedRect(in: r(3, 4, 18, 7), cornerSize: CGSize(width: 2 * k, height: 2 * k))
            path.addRoundedRect(in: r(3, 13, 18, 7), cornerSize: CGSize(width: 2 * k, height: 2 * k))
            line([(7, 7.5), (8, 7.5)]); line([(7, 16.5), (8, 16.5)])
        case .appGrid:
            for (x, y) in [(3.0, 3.0), (13.0, 3.0), (3.0, 13.0), (13.0, 13.0)] {
                path.addRoundedRect(in: r(x, y, 8, 8), cornerSize: CGSize(width: 2.5 * k, height: 2.5 * k))
            }
        case .safari:
            path.addEllipse(in: r(3, 3, 18, 18)); line([(15.5, 8.5), (13.5, 13.5), (8.5, 15.5), (10.5, 10.5), (15.5, 8.5)])
        case .people:
            path.addEllipse(in: r(5, 4, 6, 6)); path.addEllipse(in: r(14, 6, 5, 5))
            path.move(to: p(2.5, 20)); path.addQuadCurve(to: p(13.5, 20), control: p(8, 10))
            path.move(to: p(14, 14)); path.addQuadCurve(to: p(21.5, 19), control: p(20, 13))
        case .piggy:
            path.addEllipse(in: r(3, 7, 16, 12)); line([(7, 18), (7, 21)]); line([(15, 18), (15, 21)])
            line([(9, 7.5), (13, 7.5)]); path.addEllipse(in: r(19, 11, 2.5, 3)); path.addEllipse(in: r(12, 3, 3, 3))
        case .flag:
            line([(5, 21), (5, 3)]); line([(5, 4), (18, 4), (15, 8.5), (18, 13), (5, 13)])
        case .flame:
            path.move(to: p(12, 21)); path.addQuadCurve(to: p(12, 3), control: p(2, 12))
            path.addQuadCurve(to: p(12, 21), control: p(22, 12))
        case .calendar:
            path.addRoundedRect(in: r(3, 5, 18, 16), cornerSize: CGSize(width: 3 * k, height: 3 * k))
            line([(3, 10), (21, 10)]); line([(8, 3), (8, 7)]); line([(16, 3), (16, 7)])
        case .leaf:
            path.move(to: p(4, 20)); path.addQuadCurve(to: p(20, 4), control: p(4, 4))
            path.addQuadCurve(to: p(4, 20), control: p(20, 20)); line([(4, 20), (13, 11)])
        case .backup:
            path.move(to: p(7, 18)); path.addQuadCurve(to: p(7, 9), control: p(1.5, 14))
            path.addQuadCurve(to: p(17.5, 9), control: p(12, 2.5))
            path.addQuadCurve(to: p(17, 18), control: p(23.5, 13)); line([(12, 19), (12, 11)]); line([(9, 14), (12, 11), (15, 14)])
        case .key:
            path.addEllipse(in: r(3, 9, 8, 8)); line([(11, 13), (21, 13)]); line([(17, 13), (17, 16.5)]); line([(20, 13), (20, 15.5)])
        case .card:
            path.addRoundedRect(in: r(2, 5, 20, 14), cornerSize: CGSize(width: 3 * k, height: 3 * k)); line([(2, 10), (22, 10)]); line([(6, 15), (10, 15)])
        case .bell:
            path.move(to: p(5, 17)); path.addLine(to: p(6, 10))
            path.addQuadCurve(to: p(18, 10), control: p(12, 1)); path.addLine(to: p(19, 17)); path.closeSubpath()
            line([(10, 20), (14, 20)])
        case .sparkle:
            path.move(to: p(12, 3)); path.addQuadCurve(to: p(21, 12), control: p(13, 11))
            path.addQuadCurve(to: p(12, 21), control: p(13, 13)); path.addQuadCurve(to: p(3, 12), control: p(11, 13))
            path.addQuadCurve(to: p(12, 3), control: p(11, 11))
        case .chart:
            line([(3, 21), (21, 21)]); line([(6, 17), (6, 12)]); line([(11, 17), (11, 7)]); line([(16, 17), (16, 10)])
        case .plus:
            line([(12, 5), (12, 19)]); line([(5, 12), (19, 12)])
        case .minus:
            line([(5, 12), (19, 12)])
        }
        return path
    }
}
