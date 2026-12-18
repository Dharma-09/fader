import SwiftUI

enum Theme {
    static let accent = Color(red: 1.0, green: 0.45, blue: 0.28)
    static let accent2 = Color(red: 0.98, green: 0.25, blue: 0.48)
    static let gradient = LinearGradient(colors: [accent, accent2], startPoint: .leading, endPoint: .trailing)
    static let card = Color.primary.opacity(0.055)
    static let line = Color.primary.opacity(0.08)
}

/// A slider drawn in SwiftUI. `mark` draws a notch (100% for volume, 0 dB for EQ) that
/// the knob snaps to when it gets close. The bar fills from `fillFrom`: the start for a
/// volume, the middle for an EQ band.
struct FaderSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var mark: Double?
    var fillFrom: Double?
    var dimmed = false
    var height: CGFloat = 18
    var onEditingEnded: (() -> Void)?

    @State private var dragging = false

    private func fraction(_ v: Double) -> Double {
        (min(max(v, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let knob: CGFloat = height - 2
            let x = CGFloat(fraction(value)) * (w - knob) + knob / 2
            let from = fillFrom.map { CGFloat(fraction($0)) * (w - knob) + knob / 2 } ?? 0
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line).frame(height: 5)
                Capsule()
                    .fill(dimmed ? AnyShapeStyle(Color.secondary.opacity(0.5)) : AnyShapeStyle(Theme.gradient))
                    .frame(width: max(abs(x - from), 0), height: 5)
                    .offset(x: min(x, from))
                if let markX = mark.map({ CGFloat(fraction($0)) * (w - knob) + knob / 2 }), mark != range.lowerBound {
                    Capsule().fill(Color.primary.opacity(0.28)).frame(width: 2, height: 9).offset(x: markX - 1)
                }
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Color.black.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.25), radius: dragging ? 3 : 1.5, y: 0.5)
                    .frame(width: knob, height: knob)
                    .scaleEffect(dragging ? 1.12 : 1)
                    .offset(x: x - knob / 2)
            }
            .frame(height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        let f = min(max((g.location.x - knob / 2) / max(w - knob, 1), 0), 1)
                        var v = range.lowerBound + Double(f) * (range.upperBound - range.lowerBound)
                        if let mark, abs(v - mark) < (range.upperBound - range.lowerBound) * 0.025 { v = mark }
                        value = v
                    }
                    .onEnded { _ in
                        dragging = false
                        onEditingEnded?()
                    }
            )
            .animation(.easeOut(duration: 0.12), value: dragging)
        }
        .frame(height: height)
    }
}

/// A small on/off switch drawn in SwiftUI.
struct FaderSwitch: View {
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(isOn ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.line))
                .frame(width: 30, height: 18)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.2), radius: 1, y: 0.5).padding(2)
                }
                .animation(.spring(duration: 0.2), value: isOn)
        }
        .buttonStyle(.plain)
    }
}

/// A round icon button.
struct IconButton: View {
    let symbol: String
    var size: CGFloat = 26
    var active = false
    var help: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(active ? AnyShapeStyle(Theme.accent2) : AnyShapeStyle(Color.secondary))
                .frame(width: size, height: size)
                .background(Circle().fill(active ? Theme.accent2.opacity(0.14) : Theme.card))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// The app icon, or a coloured tile when there is none.
struct AppIcon: View {
    let image: NSImage?
    var size: CGFloat = 30

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: size * 0.24)
                .fill(Theme.gradient)
                .frame(width: size, height: size)
                .overlay(Image(systemName: "waveform").font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.white))
        }
    }
}
