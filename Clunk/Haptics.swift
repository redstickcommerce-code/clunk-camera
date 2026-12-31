import AudioToolbox
import UIKit

/// Physical feedback. Call from the main thread.
enum Haptics {
    private static let detent = UISelectionFeedbackGenerator()
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)

    static func prepare() {
        detent.prepare()
        heavy.prepare()
    }

    /// One click of the knob.
    static func tick(sound: Bool) {
        detent.selectionChanged()
        detent.prepare()
        if sound { AudioServicesPlaySystemSound(1104) }
    }

    /// The knob has hit its end stop.
    static func endStop() { rigid.impactOccurred(intensity: 1) }

    static func key() { rigid.impactOccurred(intensity: 0.6) }

    static func shutterDown() { rigid.impactOccurred(intensity: 0.8) }

    /// Mirror up, mirror down.
    static func shutterFire() {
        heavy.impactOccurred(intensity: 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { soft.impactOccurred(intensity: 1) }
    }
}
