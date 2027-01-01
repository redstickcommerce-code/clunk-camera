import CoreMotion
import SwiftUI

/// Which way the phone is turned. The number is how far symbols turn clockwise to stay readable.
enum Hold: Int, CaseIterable {
    /// `left` means the top of the phone points left.
    case upright = 0, left = 90, right = -90
    var sideways: Bool { self != .upright }
    var angle: Angle { .degrees(Double(rawValue)) }
}

/// Publishes only when the phone is turned, so the camera screen isn't redrawn for every small movement.
final class Stance: ObservableObject {
    static let shared = Stance()
    @Published fileprivate(set) var hold = Hold.upright
    private var watching = false

    /// Gravity works even with Portrait Orientation Lock on. Without a motion sensor, ask iOS instead.
    fileprivate func watchSystem() {
        guard !watching else { return }
        watching = true
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { _ in
            switch UIDevice.current.orientation {
            case .portrait: self.hold = .upright
            case .landscapeLeft: self.hold = .left
            case .landscapeRight: self.hold = .right
            default: break
            }
        }
    }

    fileprivate func read(degrees: Double) {
        for next in Hold.allCases where next != hold && abs(degrees - Double(next.rawValue)) < 30 { hold = next }
    }
}

/// Small movements of the phone. Drives the level line and the light that slides across the camera body.
final class Motion: ObservableObject {
    static let shared = Motion()
    /// Which way the light falls, -1...1 across and down.
    @Published private(set) var light = CGSize.zero
    /// Degrees away from level, or nil when the phone is lying flat.
    @Published private(set) var roll: Double?
    private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable else { return Stance.shared.watchSystem() }
        guard !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let g = motion?.gravity else { return }
            self.read(g)
        }
    }

    func stop() { manager.stopDeviceMotionUpdates() }

    private func read(_ g: CMAcceleration) {
        var next: Double?
        if abs(g.z) < 0.85 {
            let turn = atan2(g.x, -g.y) * 180 / .pi
            // Measured from the nearest upright or sideways hold.
            next = turn - (turn / 90).rounded() * 90
            if abs(g.z) < 0.8 { Stance.shared.read(degrees: -turn) }
        }
        if (next == nil) != (roll == nil) || abs((next ?? 0) - (roll ?? 0)) > 0.15 { roll = next }
        let fall = CGSize(width: g.x, height: -g.z)
        if abs(fall.width - light.width) + abs(fall.height - light.height) > 0.03 { light = fall }
    }
}

/// A horizon line that turns the accent colour when the phone is level.
struct LevelLine: View {
    let color: Color
    @ObservedObject private var motion = Motion.shared

    var body: some View {
        if let roll = motion.roll, abs(roll) < 30 {
            let level = abs(roll) < 0.6
            HStack(spacing: 44) {
                Capsule().frame(width: 44, height: 2)
                Capsule().frame(width: 44, height: 2)
            }
            .foregroundStyle(level ? color : .white.opacity(0.8))
            .overlay { Capsule().fill(level ? color : .white).frame(width: 36, height: 2).rotationEffect(.degrees(-roll)) }
            .shadow(color: .black.opacity(0.5), radius: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// A moulded button face whose highlight and shadow slide as the phone tilts.
struct Moulded<S: InsettableShape>: View {
    let shape: S
    let face: Color
    let side: Color
    var depth: CGFloat = 4
    var pressed = false
    @ObservedObject private var motion = Motion.shared

    var body: some View {
        let light = motion.light
        ZStack {
            shape.fill(.black.opacity(0.28)).blur(radius: 3).offset(x: light.width * 5, y: depth + 2)
            shape.fill(side).offset(y: depth)
            shape.fill(face)
                .overlay {
                    shape.fill(LinearGradient(colors: [.white.opacity(0.4), .clear, .black.opacity(0.12)],
                                              startPoint: UnitPoint(x: 0.3 - light.width * 0.6, y: 0),
                                              endPoint: UnitPoint(x: 0.7 + light.width * 0.6, y: 1)))
                }
                .overlay { shape.strokeBorder(.white.opacity(0.3), lineWidth: 1) }
                .offset(y: pressed ? depth - 1 : 0)
        }
    }
}
