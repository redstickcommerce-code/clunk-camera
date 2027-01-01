import AVFoundation
import UIKit

/// Vibration and sound together. Call from the main thread.
enum Haptics {
    private static let detent = UISelectionFeedbackGenerator()
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)

    static func prepare() {
        detent.prepare()
        heavy.prepare()
        Clicks.shared.prepare()
    }

    /// One notch of a wheel.
    static func tick() {
        detent.selectionChanged()
        detent.prepare()
        Clicks.shared.play(.tick)
    }

    /// A wheel has hit its end stop.
    static func endStop() {
        rigid.impactOccurred(intensity: 1)
        Clicks.shared.play(.knock)
    }

    static func key() {
        rigid.impactOccurred(intensity: 0.6)
        Clicks.shared.play(.key)
    }

    static func shutterDown() { rigid.impactOccurred(intensity: 0.8) }

    /// Mirror up, mirror down.
    static func shutterFire() {
        heavy.impactOccurred(intensity: 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { soft.impactOccurred(intensity: 1) }
    }
}

/// Mechanical sounds made from scratch. Each has several variations, so repeats never sound identical.
final class Clicks {
    enum Kind: CaseIterable { case tick, key, knock }
    static let shared = Clicks()

    /// 0 off, 1 follows the silent switch, 2 always on.
    static let modeKey = "sounds"
    private var players: [Kind: [AVAudioPlayer]] = [:]
    private var appliedMode = -1

    /// Keeps clicks off the soundtrack while a video records.
    var muted = false
    /// The camera runs the audio session in video mode.
    var microphone = false

    /// Call after something else has changed the audio session.
    func reclaim() { appliedMode = -1 }

    private var mode: Int { UserDefaults.standard.object(forKey: Self.modeKey) as? Int ?? 1 }

    func prepare() {
        guard mode > 0, !muted else { return }
        if appliedMode != mode, !microphone {
            appliedMode = mode
            try? AVAudioSession.sharedInstance().setCategory(mode == 2 ? .playback : .ambient, options: [.mixWithOthers])
        }
        guard players.isEmpty else { return }
        for kind in Kind.allCases {
            players[kind] = (0..<10).compactMap { _ in
                let player = try? AVAudioPlayer(data: Self.wave(kind))
                player?.prepareToPlay()
                return player
            }
        }
    }

    func play(_ kind: Kind) {
        guard mode > 0, !muted else { return }
        prepare()
        guard let choices = players[kind], let player = choices.filter({ !$0.isPlaying }).randomElement() else { return }
        player.volume = Float.random(in: 0.7...1)
        player.play()
    }

    /// A short burst of noise over a ringing body, as a 16-bit WAV file.
    private static func wave(_ kind: Kind) -> Data {
        let rate = 44_100.0
        let (pitch, length, noise, loud): (Double, Double, Double, Double)
        switch kind {
        case .tick: (pitch, length, noise, loud) = (2600, 0.018, 0.5, 0.35)
        case .key: (pitch, length, noise, loud) = (900, 0.045, 0.45, 0.5)
        case .knock: (pitch, length, noise, loud) = (240, 0.09, 0.25, 0.7)
        }
        let tone = pitch * Double.random(in: 0.9...1.1)
        let count = Int(rate * length)
        var body = Data()
        for i in 0..<count {
            let t = Double(i) / rate
            let fade = exp(-t / (length / 5))
            let hiss = Double.random(in: -1...1) * noise * exp(-t / (length / 12))
            let ring = sin(2 * .pi * tone * t) * (1 - noise)
            let sample = Int16(max(-1, min(1, (hiss + ring) * fade * loud)) * 32_000)
            withUnsafeBytes(of: sample.littleEndian) { body.append(contentsOf: $0) }
        }
        var file = Data()
        func text(_ s: String) { file.append(contentsOf: s.utf8) }
        func long(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { file.append(contentsOf: $0) } }
        func short(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { file.append(contentsOf: $0) } }
        text("RIFF"); long(36 + body.count); text("WAVEfmt "); long(16)
        short(1); short(1); long(Int(rate)); long(Int(rate) * 2); short(2); short(16)
        text("data"); long(body.count)
        file.append(body)
        return file
    }
}
