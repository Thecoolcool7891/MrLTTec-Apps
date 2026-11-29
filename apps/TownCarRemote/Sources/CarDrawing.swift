import SwiftUI

/// One little padlock over a door.
struct BadgeState: Equatable {
    var shown = false
    var up = false        // shackle lifted out of the lock body
    var flipped = false   // shackle swung around its long leg (open)
}

struct CarState: Equatable {
    var lidOpen = false
    var tail = false
    var head = false
    var rear = BadgeState()
    var front = BadgeState()
}

private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

/// The Town Car side view, drawn in a 350 x 150 box (same shapes as the web page).
enum CarPaths {
    static var lid: Path {
        var p = Path()
        p.move(to: pt(22, 74))
        p.addQuadCurve(to: pt(36, 68), control: pt(24, 69))
        p.addLine(to: pt(96, 66))
        p.addLine(to: pt(96, 72))
        p.addLine(to: pt(24, 76))
        p.closeSubpath()
        return p
    }

    static var body: Path {
        var p = Path()
        p.move(to: pt(18, 104))
        p.addLine(to: pt(18, 84))
        p.addQuadCurve(to: pt(34, 74), control: pt(20, 76))
        p.addLine(to: pt(96, 71))
        p.addLine(to: pt(110, 47))
        p.addQuadCurve(to: pt(122, 42), control: pt(114, 42))
        p.addLine(to: pt(224, 42))
        p.addQuadCurve(to: pt(238, 47), control: pt(232, 42))
        p.addLine(to: pt(264, 69))
        p.addLine(to: pt(318, 73))
        p.addQuadCurve(to: pt(332, 86), control: pt(330, 75))
        p.addLine(to: pt(332, 104))
        p.addQuadCurve(to: pt(326, 110), control: pt(332, 110))
        p.addLine(to: pt(298, 110))
        p.addArc(center: pt(278, 110), radius: 20, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: true)
        p.addLine(to: pt(104, 110))
        p.addArc(center: pt(84, 110), radius: 20, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: true)
        p.addLine(to: pt(24, 110))
        p.addQuadCurve(to: pt(18, 104), control: pt(18, 110))
        p.closeSubpath()
        return p
    }

    static var windows: Path {
        var p = Path()
        p.move(to: pt(118, 49))
        p.addLine(to: pt(170, 49))
        p.addLine(to: pt(170, 68))
        p.addLine(to: pt(104, 68))
        p.closeSubpath()
        p.move(to: pt(176, 49))
        p.addLine(to: pt(222, 49))
        p.addQuadCurve(to: pt(232, 53), control: pt(228, 49))
        p.addLine(to: pt(252, 68))
        p.addLine(to: pt(176, 68))
        p.closeSubpath()
        return p
    }

    static var doorLines: Path {
        var p = Path()
        p.move(to: pt(100, 71)); p.addLine(to: pt(100, 104))
        p.move(to: pt(173, 70)); p.addLine(to: pt(173, 106))
        p.move(to: pt(250, 70)); p.addLine(to: pt(250, 106))
        return p
    }

    static var chrome: Path {
        var p = Path()
        p.move(to: pt(24, 88)); p.addLine(to: pt(326, 88))
        return p
    }

    static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
    }

    static func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
    }
}

/// Shackle of the padlock, in the badge's own 24 x 24 box. The long leg is on the right.
struct ShackleShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: pt(8.5, 14))
        p.addLine(to: pt(8.5, 8))
        p.addArc(center: pt(12, 8), radius: 3.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: pt(15.5, 17))
        return p
    }
}

struct LockBadge: View {
    var state: BadgeState

    var body: some View {
        ZStack {
            Circle().fill(Ink.brown)
            Circle().stroke(Ink.gold, lineWidth: 1.5)
            ShackleShape()
                .stroke(Ink.gold, lineWidth: 1.6)
                .scaleEffect(x: state.flipped ? -1 : 1, y: 1, anchor: UnitPoint(x: 15.5 / 24, y: 0.5))
                .offset(y: state.up ? -4 : 0)
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Ink.gold)
                .frame(width: 11, height: 8)
                .offset(y: 3)
        }
        .frame(width: 24, height: 24)
        .scaleEffect(state.shown ? 1 : 0.3)
        .opacity(state.shown ? 1 : 0)
    }
}

struct CarDrawing: View {
    var car: CarState
    var trunkAngle: Double = 38   // how far the lid swings open (degrees), set in Settings
    var onTrunkTap: (() -> Void)? = nil   // tap the open trunk to close it in the drawing

    private static let paint = Color(hex: 0x2C2C30)
    private static let edge = Color(hex: 0x151517)
    private static let glass = Color(hex: 0x9FB0BD)
    private static let silver = Color(hex: 0xB9BCC0)

    var body: some View {
        GeometryReader { g in
            canvas
                .frame(width: 350, height: 150)
                .scaleEffect(g.size.width / 350, anchor: .topLeading)
        }
        .aspectRatio(350.0 / 150.0, contentMode: .fit)
        .accessibilityLabel("Town Car")
    }

    private var canvas: some View {
        ZStack(alignment: .topLeading) {
            Path(ellipseIn: CGRect(x: 26, y: 120, width: 300, height: 16)).fill(Color(hex: 0xCDB984))

            ZStack {
                CarPaths.lid.fill(Self.paint)
                CarPaths.lid.stroke(Self.edge, lineWidth: 0.8)
            }
            .frame(width: 350, height: 150)
            .rotationEffect(.degrees(car.lidOpen ? trunkAngle : 0), anchor: UnitPoint(x: 96.0 / 350.0, y: 69.0 / 150.0))

            CarPaths.body.fill(Self.paint)
            CarPaths.body.stroke(Self.edge, lineWidth: 0.8)
            CarPaths.windows.fill(Self.glass)
            CarPaths.doorLines.stroke(Self.edge, lineWidth: 1)
            CarPaths.chrome.stroke(Self.silver, lineWidth: 1.4)
            CarPaths.rect(150, 77, 12, 2.6, 1.3).fill(Self.silver)
            CarPaths.rect(226, 77, 12, 2.6, 1.3).fill(Self.silver)

            CarPaths.rect(18, 80, 6, 12, 1.5).fill(Color(hex: 0x7A1A14))
            CarPaths.rect(16, 78, 10, 16, 3).fill(Color(hex: 0xFF4A3A))
                .opacity(car.tail ? 1 : 0)
            CarPaths.rect(326, 78, 6, 9, 1.5).fill(Color(hex: 0xE9E1C8))
            CarPaths.rect(324, 76, 10, 13, 3).fill(Color(hex: 0xFFC24A))
                .opacity(car.head ? 1 : 0)

            CarPaths.circle(84, 110, 17).fill(Self.edge)
            CarPaths.circle(84, 110, 9).fill(Color(hex: 0xC9CCD1))
            CarPaths.circle(278, 110, 17).fill(Self.edge)
            CarPaths.circle(278, 110, 9).fill(Color(hex: 0xC9CCD1))

            LockBadge(state: car.rear).position(x: 136, y: 24)
            LockBadge(state: car.front).position(x: 212, y: 24)

            // Touch area over the back of the car (covers the lid open or closed).
            // Only works while the trunk is open, so it can never pop the real trunk.
            if car.lidOpen, let tap = onTrunkTap {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: 110, height: 100)
                    .position(x: 55, y: 50)
                    .onTapGesture { tap() }
                    .accessibilityLabel("Close trunk in the drawing")
                    .accessibilityAddTraits(.isButton)
            }
        }
        .frame(width: 350, height: 150, alignment: .topLeading)
    }
}
