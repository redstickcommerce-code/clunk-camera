import SwiftUI

/// A ridged wheel set into the camera body, seen edge-on. Roll it up or down like the wheel on a mouse.
/// It clicks at each notch, keeps spinning after a flick, and knocks at its end stops.
struct Wheel: View {
    let skin: Skin
    var size = CGSize(width: 56, height: 112)
    let name: String
    let value: String
    /// Moves one notch up (1) or down (-1). Returns false at an end stop.
    let step: (Int) -> Bool
    let reset: () -> Void

    @State private var roll: CGFloat = 0
    @State private var carry: CGFloat = 0
    @State private var lastY: CGFloat?
    @State private var atStop = false
    @State private var spin: Task<Void, Never>?

    private let notch: CGFloat = 16

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18).fill(skin.deep)
            tread
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(5)
            HStack {
                Capsule().fill(skin.pop).frame(width: 5, height: 14)
                Spacer()
                Capsule().fill(skin.pop).frame(width: 5, height: 14)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { touch in
                    if let lastY {
                        move(lastY - touch.location.y)
                    } else {
                        spin?.cancel()
                        atStop = false
                    }
                    lastY = touch.location.y
                }
                .onEnded { touch in
                    lastY = nil
                    coast(from: -touch.velocity.height)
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

    /// Ridges on a cylinder: evenly spaced around it, so they bunch up and darken toward the top and bottom edges.
    private var tread: some View {
        Canvas { context, area in
            let radius = area.height / 2
            context.fill(Path(CGRect(origin: .zero, size: area)), with: .color(skin.keyLow))
            let reach = Int(radius * .pi / 2 / notch) + 2
            let first = Int((roll / notch).rounded(.down))
            for i in (first - reach)...(first + reach) {
                let turn = (CGFloat(i) * notch - roll) / radius
                guard abs(turn) < .pi / 2 else { continue }
                let height = max(notch * 0.62 * cos(turn), 1)
                let y = radius + radius * sin(turn)
                let ridge = CGRect(x: 2, y: y - height / 2, width: area.width - 4, height: height)
                context.fill(Path(roundedRect: ridge, cornerRadius: min(4, height / 2)), with: .color(skin.key))
            }
            context.fill(Path(CGRect(origin: .zero, size: area)),
                         with: .linearGradient(Gradient(colors: [.black.opacity(0.6), .clear, .white.opacity(0.18), .clear, .black.opacity(0.6)]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: area.height)))
        }
    }

    /// Rolls by some points, up being positive. Returns false once the wheel is against a stop.
    @discardableResult
    private func move(_ distance: CGFloat) -> Bool {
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
