import AppKit
import SidestageCore
import SwiftUI

extension StatusColor {
    var color: Color {
        isAccent ? .accentColor : Color(red: red, green: green, blue: blue)
    }
}

extension View {
    /// Rule 23: draws `look` over a `side` x `side` icon square (nothing when nil).
    func statusLayer(_ look: StatusLook?, side: CGFloat) -> some View {
        modifier(StatusLayerModifier(look: look, side: side))
    }
}

/// The status layer of one icon: a coloured glow behind it (breathing for `pulse`), the
/// status image over it or in its place (animated frames chosen from the clock, as
/// `LooseItemView` does), and a badge at its top-trailing corner.
struct StatusLayerModifier: ViewModifier {
    let look: StatusLook?
    let side: CGFloat

    func body(content: Content) -> some View {
        if let look {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !look.isAnimated)) { context in
                layered(content, look, time: context.date.timeIntervalSinceReferenceDate)
            }
        } else {
            content
        }
    }

    private func layered(_ content: Content, _ look: StatusLook, time: Double) -> some View {
        let replaces = look.image != nil && look.imageMode == .replace
        return ZStack {
            if let effect = look.effect {
                glow(effect, color: look.effectColor.color, time: time)
            }
            content.opacity(replaces ? 0 : 1)
            if let image = look.image {
                frame(of: image, time: time)
            }
        }
        .frame(width: side, height: side)
        .overlay(alignment: .topTrailing) {
            badge(look.badge)
                .offset(x: side * 0.12, y: -side * 0.12)
                .allowsHitTesting(false)
        }
    }

    /// The light behind the icon: a tile of coloured glass a little larger than the icon, with
    /// a bright rim and a wide glow around it, so the state catches the eye from afar. `pulse`
    /// breathes slowly (about 2 s a breath).
    private func glow(_ effect: StatusEffect, color: Color, time: Double) -> some View {
        let breathe = effect == .pulse ? 0.5 + 0.5 * sin(time * .pi) : 1
        let tile = side + 4
        let shape = RoundedRectangle(cornerRadius: tile * 0.24, style: .continuous)
        return ZStack {
            // Wide soft halo.
            shape.fill(color.opacity(0.55 + 0.35 * breathe))
                .frame(width: tile, height: tile)
                .blur(radius: side * (0.10 + 0.06 * breathe))
            // The lit glass tile with its rim.
            shape.fill(
                LinearGradient(
                    colors: [color.opacity(0.75), color.opacity(0.45 + 0.2 * breathe)],
                    startPoint: .top, endPoint: .bottom)
            )
            .overlay(shape.strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
            .overlay(shape.strokeBorder(color.opacity(0.9), lineWidth: 1.5).blur(radius: 1))
            .frame(width: tile, height: tile)
            .shadow(color: color.opacity(0.6 + 0.4 * breathe), radius: 5 + 5 * breathe)
        }
        .allowsHitTesting(false)
    }

    private func frame(of animation: StatusAnimation, time: Double) -> some View {
        let index = animation.frameIndex(at: time)
        return Image(decorative: animation.frames[index], scale: 1)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: side, height: side)
            .allowsHitTesting(false)
    }

    @ViewBuilder private func badge(_ badge: StatusLook.Badge) -> some View {
        let diameter = max(10, side * 0.36)
        switch badge {
        case .none:
            EmptyView()
        case .dot(let color):
            Circle()
                .fill(color.color)
                .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1))
                .frame(width: diameter * 0.7, height: diameter * 0.7)
                .shadow(color: .black.opacity(0.3), radius: 1, y: 0.5)
        case .count(let count):
            Text(count > 99 ? "99+" : "\(count)")
                .font(.system(size: diameter * 0.6, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, diameter * 0.18)
                .frame(minWidth: diameter, minHeight: diameter)
                .background(Capsule().fill(StatusColor.blue.color))
                .overlay(Capsule().stroke(Color.white.opacity(0.85), lineWidth: 1))
                .fixedSize()
                .shadow(color: .black.opacity(0.3), radius: 1, y: 0.5)
        case .symbol(let name, let color):
            let size = max(12, side * 0.4)
            Image(systemName: name)
                .font(.system(size: size * 0.56, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(color.color))
                .overlay(Circle().stroke(Color.white.opacity(0.9), lineWidth: 1))
                .shadow(color: color.color.opacity(0.8), radius: 3)
        }
    }
}
