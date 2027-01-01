import SwiftUI

/// A ridged wheel set into the camera body, seen edge-on. Roll it like the wheel on a mouse: up, or left when it lies flat.
/// It clicks at each notch, keeps spinning after a flick, and knocks at its end stops.
struct Wheel: View {
    var axis = Axis.vertical
    let color: Color
    let ground: Color
    let size: CGSize
    let name: String
    let value: String
    /// Moves one notch up (1) or down (-1). Returns false at an end stop.
    let step: (Int) -> Bool
    let reset: () -> Void
    /// Called whenever the wheel moves, so its scale can be shown.
    var moved: () -> Void = {}

    @State private var roll: CGFloat = 0
    @State private var carry: CGFloat = 0
    @State private var last: CGFloat?
    @State private var atStop = false
    @State private var spin: Task<Void, Never>?

    private let notch: CGFloat = 16

    var body: some View {
        ZStack {
            Well(shape: RoundedRectangle(cornerRadius: 12), ground: ground)
            tread
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .padding(4)
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { touch in
                    let now = axis == .vertical ? touch.location.y : touch.location.x
                    if let last {
                        move(last - now)
                    } else {
                        spin?.cancel()
                        atStop = false
                    }
                    last = now
                }
                .onEnded { touch in
                    last = nil
                    coast(from: axis == .vertical ? -touch.velocity.height : -touch.velocity.width)
                }
        )
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            spin?.cancel()
            reset()
            Haptics.endStop()
        })
        .onDisappear { spin?.cancel() }
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            if direction == .increment { _ = step(1) } else if direction == .decrement { _ = step(-1) }
        }
    }

    /// Ridges on a cylinder: evenly spaced around it, so they bunch up and darken toward both ends of its travel.
    private var tread: some View {
        let low = color.shaded(-0.3)
        return Canvas { context, area in
            let upright = axis == .vertical
            let long = upright ? area.height : area.width
            let across = upright ? area.width : area.height
            let radius = long / 2
            func slab(at y: CGFloat, _ height: CGFloat, inset: CGFloat) -> CGRect {
                upright ? CGRect(x: inset, y: y - height / 2, width: across - inset * 2, height: height)
                    : CGRect(x: y - height / 2, y: inset, width: height, height: across - inset * 2)
            }
            context.fill(Path(CGRect(origin: .zero, size: area)), with: .color(low))
            let reach = Int(radius * .pi / 2 / notch) + 2
            let first = Int((roll / notch).rounded(.down))
            for i in (first - reach)...(first + reach) {
                let turn = (CGFloat(i) * notch - roll) / radius
                guard abs(turn) < .pi / 2 else { continue }
                let height = max(notch * 0.66 * cos(turn), 1)
                let y = radius + radius * sin(turn)
                context.fill(Path(roundedRect: slab(at: y, height, inset: 5), cornerRadius: min(4, height / 2)), with: .color(color))
                // A lit edge on each ridge.
                context.fill(Path(roundedRect: slab(at: y - height * 0.36, max(height * 0.18, 0.5), inset: 7), cornerRadius: 1), with: .color(.white.opacity(0.35)))
            }
            context.fill(Path(CGRect(origin: .zero, size: area)),
                         with: .linearGradient(Gradient(colors: [.black.opacity(0.55), .clear, .white.opacity(0.14), .clear, .black.opacity(0.55)]),
                                               startPoint: .zero, endPoint: upright ? CGPoint(x: 0, y: long) : CGPoint(x: long, y: 0)))
        }
    }

    /// Rolls by some points, up being positive. Returns false once the wheel is against a stop.
    @discardableResult
    private func move(_ distance: CGFloat) -> Bool {
        if distance != 0 { moved() }
        carry += distance
        roll += distance
        while abs(carry) >= notch {
            let way = carry > 0 ? 1 : -1
            guard step(way) else {
                roll -= carry
                carry = 0
                if !atStop {
                    atStop = true
                    Haptics.endStop()
                }
                return false
            }
            atStop = false
            carry -= CGFloat(way) * notch
            Haptics.tick()
        }
        return true
    }

    private func coast(from speed: CGFloat) {
        spin?.cancel()
        spin = Task { @MainActor in
            var speed = min(max(speed, -2200), 2200)
            while abs(speed) > 50 {
                guard move(speed / 60) else { return }
                speed *= 0.94
                try? await Task.sleep(for: .milliseconds(16))
                if Task.isCancelled { return }
            }
            // Settle into the nearest notch.
            withAnimation(.easeOut(duration: 0.12)) { roll -= carry }
            carry = 0
        }
    }
}
