import SwiftUI

/// A hollow in the camera body that a control sits in.
struct Well<S: InsettableShape>: View {
    let shape: S
    let ground: Color

    var body: some View {
        shape.fill(ground.shaded(-0.28))
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [ground.shaded(-0.45), ground.shaded(-0.28), ground.shaded(0.16)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 2)
            }
    }
}

/// A round push button. Its symbol turns to stay readable.
struct RoundKey: View {
    let skin: Skin
    let ground: Color
    var on = false
    let hold: Hold
    let symbol: Text
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.key()
            action()
        } label: {
            symbol.font(.system(size: 26, weight: .heavy, design: .rounded)).rotationEffect(hold.angle)
        }
        .buttonStyle(RoundKeyStyle(skin: skin, ground: ground, on: on))
    }
}

private struct RoundKeyStyle: ButtonStyle {
    let skin: Skin
    let ground: Color
    let on: Bool

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        return ZStack {
            Well(shape: Circle(), ground: ground)
            Moulded(shape: Circle(), face: on ? skin.pop : skin.dark, side: (on ? skin.pop : skin.dark).shaded(-0.5), depth: 4, pressed: down)
                .overlay { configuration.label.foregroundStyle(on ? skin.onPop : .white).offset(y: down ? 3 : 0) }
                .frame(width: 62, height: 62).offset(y: -2)
        }
        .frame(width: 73, height: 73)
        .contentShape(Circle())
    }
}

/// The flash slide: up is off, down uncovers the accent colour.
struct FlashSlide: View {
    let skin: Skin
    let ground: Color
    let flash: Flash
    let symbol: String
    let hold: Hold
    let toggle: () -> Void

    var body: some View {
        let on = flash != .off
        ZStack(alignment: .top) {
            Well(shape: Capsule(), ground: ground)
            Capsule().fill(skin.pop).padding(5).opacity(on ? 1 : 0)
            Image(systemName: symbol).font(.system(size: 26, weight: .heavy)).foregroundStyle(skin.onPop)
                .rotationEffect(hold.angle).frame(height: 73).opacity(on ? 1 : 0)
            Moulded(shape: Circle(), face: skin.dark, side: skin.dark.shaded(-0.5), depth: 4)
                .frame(width: 62, height: 62).offset(y: on ? 86 : 4)
        }
        .frame(width: 73, height: 156)
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 0).onEnded { touch in
            let y = touch.translation.height
            // A tap flips it. A slide only counts toward the open side.
            if abs(y) < 8 || (y > 0) != on { toggle() }
        })
        .animation(.snappy(duration: 0.18), value: on)
        .accessibilityElement()
        .accessibilityLabel("Flash")
        .accessibilityValue(flash.rawValue)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
    }
}

/// A small numbered drum for the lenses, with the selfie camera at the top. Tap for the next one, or roll it.
struct LensDrum: View {
    let skin: Skin
    let ground: Color
    let stops: [Lens?]
    let now: Lens?
    /// Shown in place of the lens number after pinching.
    let zoom: String?
    let hold: Hold
    let pick: (Lens?) -> Void
    @State private var drag: CGFloat = 0
    private let pitch: CGFloat = 46

    private var index: Int { stops.firstIndex(of: now) ?? 0 }

    var body: some View {
        ZStack {
            Well(shape: RoundedRectangle(cornerRadius: 12), ground: ground)
            ZStack {
                skin.dark
                ForEach(stops.indices, id: \.self) { i in
                    face(i).rotationEffect(hold.angle).offset(y: CGFloat(i - index) * pitch + drag)
                }
                LinearGradient(colors: [.black.opacity(0.75), .clear, .clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            }
            .frame(width: 63, height: 63)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .frame(width: 73, height: 73)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag = min(max($0.translation.height, -pitch), pitch) }
                .onEnded { touch in
                    let y = touch.translation.height
                    if abs(y) < 6 { go((index + 1) % stops.count) } else { go(index + (abs(y) < 14 ? 0 : y < 0 ? 1 : -1)) }
                }
        )
        .accessibilityElement()
        .accessibilityLabel("Lens")
        .accessibilityValue(now.map { "\(zoom ?? $0.rawValue)" } ?? "Selfie")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { go((index + 1) % stops.count) }
        .accessibilityAdjustableAction { go(index + ($0 == .increment ? 1 : -1)) }
    }

    @ViewBuilder private func face(_ i: Int) -> some View {
        Group {
            if i == index, let zoom {
                Text(zoom).font(.system(size: 18, weight: .heavy, design: .rounded))
            } else if let lens = stops[i] {
                Text(lens.rawValue).font(.system(size: 26, weight: .heavy, design: .rounded))
            } else {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 23, weight: .heavy))
            }
        }
        .foregroundStyle(.white).frame(width: 60, height: 40)
    }

    private func go(_ next: Int) {
        guard stops.indices.contains(next) else {
            Haptics.endStop()
            withAnimation(.snappy(duration: 0.18)) { drag = 0 }
            return
        }
        if next != index { Haptics.tick() }
        withAnimation(.snappy(duration: 0.18)) {
            drag = 0
            if next != index { pick(stops[next]) }
        }
    }
}

/// The scale that appears beside a wheel while it rolls.
struct WheelScale: View {
    let axis: Axis
    let count: Int
    let position: Int
    let home: Int
    let color: Color

    var body: some View {
        Canvas { context, size in
            let long = axis == .vertical ? size.height : size.width
            let wide = axis == .vertical ? size.width : size.height
            func bar(at place: CGFloat, length: CGFloat, thick: CGFloat) -> Path {
                // Hangs from the outer edge: right for the side wheel, top for the top one.
                let r = axis == .vertical
                    ? CGRect(x: wide - length, y: place - thick / 2, width: length, height: thick)
                    : CGRect(x: place - thick / 2, y: 0, width: thick, height: length)
                return Path(roundedRect: r, cornerRadius: thick / 2)
            }
            for i in 0..<count where i != position {
                let away = CGFloat(i - position) * 12
                guard abs(away) < long / 2 else { continue }
                let fade = 1 - abs(away) / (long / 2)
                let major = (i - home) % 3 == 0
                context.fill(bar(at: long / 2 + away, length: 14, thick: 4), with: .color(.white.opacity((major ? 1 : 0.55) * min(fade * 2, 1))))
            }
            context.fill(bar(at: long / 2, length: 20, thick: 4), with: .color(color))
        }
        .frame(width: axis == .vertical ? 20 : 190, height: axis == .vertical ? 190 : 20)
        .shadow(color: .black.opacity(0.6), radius: 2)
    }
}

/// A strip you slide sideways under a fixed pointer. Double-tap puts it back.
struct Ruler: View {
    let name: String
    let icon: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var home: Double = 0
    let text: (Double) -> String
    let color: Color
    @State private var start: Double?
    private let gap: CGFloat = 10

    private func set(_ next: Double) {
        let snapped = min(max((next / step).rounded() * step, range.lowerBound), range.upperBound)
        guard abs(snapped - value) > step / 2 else { return }
        value = snapped
        Haptics.tick()
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).frame(width: 26)
            Canvas { context, size in
                let middle = size.width / 2
                let now = value / step
                let first = Int((range.lowerBound / step).rounded()), last = Int((range.upperBound / step).rounded())
                let zero = Int((home / step).rounded())
                for i in first...last {
                    let x = middle + CGFloat(Double(i) - now) * gap
                    guard x > 0, x < size.width else { continue }
                    let fade = 1 - abs(x - middle) / middle
                    let major = (i - zero) % 10 == 0
                    context.fill(Path(roundedRect: CGRect(x: x - 2, y: 8, width: 4, height: 20), cornerRadius: 2),
                                 with: .color(.white.opacity((major ? 1 : 0.45) * min(Double(fade) * 2, 1))))
                    if i == zero { context.fill(Path(ellipseIn: CGRect(x: x - 3, y: 34, width: 6, height: 6)), with: .color(.white)) }
                }
                context.fill(Path(roundedRect: CGRect(x: middle - 2, y: 0, width: 4, height: 28), cornerRadius: 2), with: .color(color))
            }
            .frame(height: 44)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { touch in
                        let from = start ?? value
                        start = from
                        set(from - Double(touch.translation.width / gap) * step)
                    }
                    .onEnded { _ in start = nil }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                value = home
                Haptics.endStop()
            })
            Text(text(value)).font(.system(size: 14, weight: .semibold, design: .monospaced)).frame(width: 54, alignment: .trailing)
        }
        .foregroundStyle(.white)
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue(text(value))
        .accessibilityAdjustableAction { set(value + ($0 == .increment ? step : -step)) }
    }
}
