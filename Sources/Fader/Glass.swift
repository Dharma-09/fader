import SwiftUI

// Liquid Glass on macOS 26 Tahoe, when built with Xcode 26 (Swift 6.2). Older macOS,
// and builds with an older Xcode, keep the flat tinted look.

extension View {
    /// A card made of glass, or a soft tinted card before macOS 26.
    @ViewBuilder
    func glassCard(cornerRadius: CGFloat = 12, tint: Color? = nil, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(liquidGlass(tint: tint, interactive: interactive), in: shape)
        } else {
            self.background(shape.fill(tint.map { $0.opacity(0.12) } ?? Color.primary.opacity(0.055)))
        }
        #else
        self.background(shape.fill(tint.map { $0.opacity(0.12) } ?? Color.primary.opacity(0.055)))
        #endif
    }

    /// A glass capsule or circle for small controls.
    @ViewBuilder
    func glassCapsule(tint: Color? = nil, interactive: Bool = true) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(liquidGlass(tint: tint, interactive: interactive), in: Capsule())
        } else {
            self.background(Capsule().fill(tint.map { $0.opacity(0.14) } ?? Color.primary.opacity(0.055)))
        }
        #else
        self.background(Capsule().fill(tint.map { $0.opacity(0.14) } ?? Color.primary.opacity(0.055)))
        #endif
    }

    /// Groups glass shapes so macOS draws them together, which is faster and lets
    /// neighbouring shapes blend.
    @ViewBuilder
    func glassGroup(spacing: CGFloat = 8) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// The main button of a view: glass on macOS 26, filled before.
    @ViewBuilder
    func prominentButton() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
        #else
        self.buttonStyle(.borderedProminent)
        #endif
    }

    /// The panel behind a whole menu, for screenshots outside the menu bar.
    @ViewBuilder
    func glassPanel() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        } else {
            self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        #else
        self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        #endif
    }
}

#if compiler(>=6.2)
@available(macOS 26.0, *)
private func liquidGlass(tint: Color?, interactive: Bool) -> Glass {
    var glass = Glass.regular
    if let tint { glass = glass.tint(tint.opacity(0.35)) }
    if interactive { glass = glass.interactive() }
    return glass
}
#endif
