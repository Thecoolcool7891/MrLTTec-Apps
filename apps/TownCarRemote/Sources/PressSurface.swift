import SwiftUI

enum SurfaceKind { case leather, row }

/// A remote button. With `hold` on it needs a half-second press and hold:
/// a gold ring traces the edge while you hold, and it fires when the ring closes.
struct PressSurface<Content: View>: View {
    var kind: SurfaceKind
    var hold: Bool
    var action: () -> Void
    var onTooShort: () -> Void
    @ViewBuilder var content: () -> Content

    @State private var pressing = false
    @State private var progress: CGFloat = 0
    @State private var fired = false

    private var radius: CGFloat { kind == .leather ? 18 : 16 }
    private var fill: Color {
        if kind == .leather { return pressing ? Ink.leatherDown : Ink.leather }
        return pressing ? Ink.rowDown : Ink.rowBg
    }
    private var edge: Color { kind == .leather ? Ink.leatherEdge : Ink.rowEdge }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    var body: some View {
        if hold {
            content()
                .background(fill, in: shape)
                .overlay(shape.stroke(edge, lineWidth: 1))
                .overlay(
                    shape.trim(from: 0, to: progress)
                        .stroke(Ink.gold, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                )
                .scaleEffect(pressing ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: pressing)
                .contentShape(shape)
                .onLongPressGesture(minimumDuration: 0.5, maximumDistance: 40, perform: {
                    fired = true
                    withAnimation(.easeOut(duration: 0.2)) { progress = 0 }
                    action()
                }, onPressingChanged: { isPressing in
                    pressing = isPressing
                    if isPressing {
                        fired = false
                        progress = 0
                        withAnimation(.linear(duration: 0.5)) { progress = 1 }
                    } else {
                        withAnimation(.easeOut(duration: 0.2)) { progress = 0 }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            if !fired { onTooShort() }
                        }
                    }
                })
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { action() }
        } else if kind == .leather {
            Button(action: action) { content() }.buttonStyle(LeatherStyle())
        } else {
            Button(action: action) { content() }.buttonStyle(RowStyle())
        }
    }
}

/// Signal bars + Close / Nearby / Far from the Bluetooth signal strength.
struct DistanceMeter: View {
    var rssi: Int?

    var body: some View {
        if let r = rssi {
            HStack(spacing: 4) {
                Image(systemName: "cellularbars", variableValue: level(r))
                    .font(.system(size: 11))
                    .foregroundStyle(Ink.brown)
                Text(label(r))
                    .font(.system(size: 12))
                    .foregroundStyle(Ink.muted)
            }
            .animation(.easeInOut(duration: 0.3), value: label(r))
        }
    }

    private func level(_ r: Int) -> Double {
        if r >= -60 { return 1.0 }
        if r >= -72 { return 0.75 }
        if r >= -84 { return 0.5 }
        return 0.25
    }

    private func label(_ r: Int) -> String {
        if r >= -60 { return "Close" }
        if r >= -72 { return "Nearby" }
        if r >= -84 { return "Far" }
        return "Very far"
    }
}
