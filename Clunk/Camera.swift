import AVFoundation
import CoreImage
import Photos
import SwiftUI

enum Dial: String, CaseIterable, Identifiable {
    case exposure = "Exposure", shutter = "Shutter", iso = "ISO", white = "Kelvin", focus = "Focus"
    case strength = "Strength", warmth = "Warmth", tint = "Tint", grain = "Grain", range = "HDR", wear = "Tape wear"
    var id: String { rawValue }
    var home: Int {
        switch self {
        case .exposure: return 9
        case .warmth, .tint: return 10
        case .strength: return 20
        case .wear: return 5
        case .grain: return 2
        case .shutter, .iso, .white, .focus, .range: return 0
        }
    }

    var icon: String {
        switch self {
        case .exposure: return "plusminus"
        case .shutter: return "camera.aperture"
        case .iso: return "square.grid.2x2.fill"
        case .white: return "thermometer.medium"
        case .focus: return "scope"
        case .strength: return "circle.lefthalf.filled"
        case .warmth: return "sun.max.fill"
        case .tint: return "drop.fill"
        case .grain: return "circle.grid.3x3.fill"
        case .range: return "sun.haze.fill"
        case .wear: return "recordingtape"
        }
    }

    /// Set by hand in Manual, and always on Auto otherwise.
    static let byHand: [Dial] = [.shutter, .iso, .white, .focus]
    static let finish: [Dial] = [.strength, .warmth, .tint, .grain, .range]
}

enum Lens: String, CaseIterable, Identifiable {
    case ultra = ".5", wide = "1", crop = "2"
    var id: String { rawValue }
}

enum Flash: String, CaseIterable {
    case off, auto, on, torch
}

/// The live histogram. Kept apart from `Camera` so it can refresh without redrawing the whole screen.
final class Scope: ObservableObject {
    @Published var lists: [[Float]] = []
}

final class Camera: NSObject, ObservableObject {
    // MARK: What the screen shows

    let scope = Scope()
    let roll = Roll()

    @Published var problem: String?
    @Published var notice: String?
    @Published var dial: Dial = .exposure
    @Published private(set) var manual = false
    @Published private(set) var position: [Dial: Int] = Dictionary(uniqueKeysWithValues: Dial.allCases.map { ($0, $0.home) })
    @Published private(set) var shutterStops: [(String, Double)] = []
    @Published private(set) var isoStops: [Int] = []
    @Published private(set) var canFocus = false
    @Published private(set) var canWhite = false
    @Published private(set) var hasRAW = false
    @Published private(set) var hasTorch = false
    @Published private(set) var hasFlash = false
    @Published private(set) var hasUltra = false
    @Published private(set) var flash = Flash(rawValue: UserDefaults.standard.string(forKey: "flash") ?? "") ?? .off
    @Published private(set) var ultra = false
    @Published private(set) var zoom: CGFloat = 1
    @Published private(set) var front = false
    @Published private(set) var readout = ""
    @Published private(set) var lastShot: UIImage?
    @Published private(set) var looks: [Look] = Look.all

    @Published var lookID: String = UserDefaults.standard.string(forKey: "look") ?? "porch" {
        didSet { UserDefaults.standard.set(lookID, forKey: "look"); rebuild() }
    }
    @Published var ratio: String = UserDefaults.standard.string(forKey: "ratio") ?? "3:4" {
        didSet { UserDefaults.standard.set(ratio, forKey: "ratio"); rebuild() }
    }
    @Published var raw: Bool = UserDefaults.standard.bool(forKey: "raw") {
        didSet { UserDefaults.standard.set(raw, forKey: "raw") }
    }
    @Published var natural: Bool = UserDefaults.standard.bool(forKey: "natural") {
        didSet { UserDefaults.standard.set(natural, forKey: "natural") }
    }
    @Published var heic: Bool = UserDefaults.standard.bool(forKey: "heic") {
        didSet { UserDefaults.standard.set(heic, forKey: "heic") }
    }
    @Published var stamp: Bool = UserDefaults.standard.bool(forKey: "stamp") {
        didSet { UserDefaults.standard.set(stamp, forKey: "stamp"); rebuild() }
    }
    @Published var mirror: Bool = UserDefaults.standard.object(forKey: "mirror") as? Bool ?? true {
        didSet { UserDefaults.standard.set(mirror, forKey: "mirror") }
    }
    @Published var zebra: Bool = UserDefaults.standard.bool(forKey: "zebra") {
        didSet { UserDefaults.standard.set(zebra, forKey: "zebra"); shareAids() }
    }
    @Published var peaking: Bool = UserDefaults.standard.object(forKey: "peaking") as? Bool ?? true {
        didSet { UserDefaults.standard.set(peaking, forKey: "peaking"); shareAids() }
    }
    /// 0 off, 1 colour, 2 mono.
    @Published var histogram: Int = UserDefaults.standard.object(forKey: "histogram") as? Int ?? 1 {
        didSet { UserDefaults.standard.set(histogram, forKey: "histogram"); shareAids() }
    }
    /// Keeps the exposure and finish dials for the next launch.
    @Published var remember: Bool = UserDefaults.standard.bool(forKey: "remember") {
        didSet { UserDefaults.standard.set(remember, forKey: "remember"); rememberDials() }
    }

    @Published private(set) var video = false
    @Published private(set) var recording = false
    /// Seconds recorded so far.
    @Published private(set) var recorded = 0
    /// The old camera that movies imitate.
    @Published var reel: Reel = Camera.savedReel {
        didSet {
            UserDefaults.standard.set(reel.rawValue, forKey: "reel")
            if !dials.contains(dial) { dial = .exposure }
            shareTape()
        }
    }
    @Published var tapeDate: Bool = UserDefaults.standard.object(forKey: "tapeDate") as? Bool ?? true {
        didSet { UserDefaults.standard.set(tapeDate, forKey: "tapeDate"); shareTape() }
    }

    @Published var oldSound: Bool = UserDefaults.standard.object(forKey: "oldSound") as? Bool ?? true {
        didSet { UserDefaults.standard.set(oldSound, forKey: "oldSound"); shareTape() }
    }

    /// Versions before 2.4 only had VHS, on or off.
    private static var savedReel: Reel {
        let saved = UserDefaults.standard
        return Reel(rawValue: saved.string(forKey: "reel") ?? "") ?? (saved.object(forKey: "vhs") as? Bool == false ? .clean : .vhs)
    }

    /// True while movies are being made to look old.
    var vintage: Bool { video && reel != .clean }

    static let ratios: [(String, CGFloat)] = [("3:4", 3.0 / 4), ("2:3", 2.0 / 3), ("1:1", 1), ("9:16", 9.0 / 16)]
    var ratioValue: CGFloat { Self.ratios.first { $0.0 == ratio }?.1 ?? 0.75 }

    /// Live meter readings, shown while a dial is on Auto.
    @Published private(set) var live: [Dial: String] = [:]
    /// How far a hand-set exposure is from what the meter wants.
    @Published private(set) var meterNote: String?

    /// Receives each finished viewfinder frame on the main thread.
    var onFrame: ((CIImage) -> Void)?

    // MARK: Used only on `queue`

    private let queue = DispatchQueue(label: "clunk.camera")
    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var jobs: [Int64: PhotoJob] = [:]
    private var meter: DispatchSourceTimer?
    private var configured = false
    private var bias: Float = 0
    private var wantedDuration: Double?
    private var wantedISO: Float?
    private var wantedFocus: Float?
    private var wantedWhite: Float?
    private var filming = false
    private let audioOutput = AVCaptureAudioDataOutput()

    // MARK: Used only on `frameQueue`

    private var recorder: Recorder?
    private var recordingWanted = false
    private var recordSound = false
    private var flipRecording = false
    private let screenProjector = Projector()
    private let movieProjector = Projector()
    private var lastBeat = 0

    // MARK: Picture recipe, shared between queues

    private let frameQueue = DispatchQueue(label: "clunk.frames", qos: .userInteractive)
    private let baker = DispatchQueue(label: "clunk.bake", qos: .userInitiated)
    private let work = DispatchQueue(label: "clunk.develop", qos: .userInitiated)
    private let lock = NSLock()
    private var sharedRecipe: Recipe?
    private var sharedPunch: CGFloat = 1
    private var sharedZoom: CGFloat = 1
    private var sharedAids = Aids()
    private var sharedTape: Tape?
    private var sharedOldSound = true
    private var sharedHold = Hold.upright
    private var frameCount = 0
    private var punchReset: DispatchWorkItem?

    private static let allShutter: [(String, Double)] = {
        let under: [Double] = [8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000, 800, 640, 500, 400, 320, 250,
                               200, 160, 125, 100, 80, 60, 50, 40, 30, 25, 20, 15, 13, 10, 8, 6, 5, 4]
        let fast = under.map { ("1/\(Int($0))", 1 / $0) }
        let slow: [(String, Double)] = [("0.3s", 0.3), ("0.4s", 0.4), ("0.5s", 0.5), ("0.6s", 0.6), ("0.8s", 0.8), ("1s", 1)]
        return fast + slow
    }()

    private static let allISO = [25, 32, 40, 50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800,
                                 1000, 1250, 1600, 2000, 2500, 3200, 4000, 5000, 6400]

    private static let whiteStops = Array(stride(from: 2600, through: 9000, by: 200))

    override init() {
        super.init()
        looks = Look.all + LUTLibrary.shared.ids.map(Look.find)
        if !looks.contains(where: { $0.id == lookID }) { lookID = "plain" }
        if remember, let saved = UserDefaults.standard.dictionary(forKey: "dials") as? [String: Int] {
            for d in [Dial.exposure] + Dial.finish {
                if let i = saved[d.rawValue] { position[d] = min(max(i, 0), labels(d).count - 1) }
            }
            bias = Float((position[.exposure] ?? 9) - 9) / 3
        }
        if flash == .torch { flash = .off }
        lastShot = roll.shots.first.flatMap { roll.thumbnail($0) }
        shareAids()
        rebuild()
        #if DEBUG
        // Gives the interface tests something to open; the simulator has no camera.
        if ProcessInfo.processInfo.arguments.contains("-seedRoll"), roll.shots.isEmpty {
            let size = CGSize(width: 900, height: 1200)
            let picture = UIGraphicsImageRenderer(size: size).image { c in
                for i in 0..<12 {
                    UIColor(hue: CGFloat(i) / 12, saturation: 0.6, brightness: 0.9, alpha: 1).setFill()
                    c.fill(CGRect(x: 0, y: CGFloat(i) * 100, width: 900, height: 100))
                }
            }
            if let data = picture.jpegData(compressionQuality: 0.9) {
                roll.add(photo: data, dng: nil, thumb: picture, edit: Edit(), natural: false, date: Date())
            }
        }
        #endif
    }

    private func rememberDials() {
        let kept = remember ? [Dial.exposure] + Dial.finish : []
        let values = Dictionary(uniqueKeysWithValues: kept.map { ($0.rawValue, position[$0] ?? $0.home) })
        UserDefaults.standard.set(values, forKey: "dials")
    }

    // MARK: Starting and stopping

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            guard allowed else {
                DispatchQueue.main.async { self.problem = "Clunk needs the camera. Turn it on in Settings, Clunk." }
                return
            }
            self.queue.async {
                if !self.configured { self.configure(front: false, ultra: false) }
                guard self.configured else { return }
                if self.filming, self.session.outputs.contains(self.audioOutput) { self.takeAudioSession() }
                if !self.session.isRunning { self.session.startRunning() }
                self.startMeter()
            }
        }
    }

    func stop() {
        stopRecording()
        queue.async {
            self.meter?.cancel()
            self.meter = nil
            if self.session.isRunning { self.session.stopRunning() }
        }
        if flash == .torch { flash = .off }
    }

    private func configure(front: Bool, ultra: Bool) {
        let side: AVCaptureDevice.Position = front ? .front : .back
        let kind: AVCaptureDevice.DeviceType = ultra ? .builtInUltraWideCamera : .builtInWideAngleCamera
        guard let next = AVCaptureDevice.default(kind, for: .video, position: side),
              let input = try? AVCaptureDeviceInput(device: next) else {
            DispatchQueue.main.async { self.problem = "This camera isn’t available." }
            return
        }
        let sound = filming && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if sound { takeAudioSession() }
        session.beginConfiguration()
        // The app runs the audio session itself, so clicks and haptics keep working beside the microphone.
        session.automaticallyConfiguresApplicationAudioSession = false
        session.sessionPreset = .photo
        for old in session.inputs { session.removeInput(old) }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            DispatchQueue.main.async { self.problem = "The camera couldn’t start." }
            return
        }
        session.addInput(input)
        if filming, session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        if sound, let mic = AVCaptureDevice.default(for: .audio), let heard = try? AVCaptureDeviceInput(device: mic), session.canAddInput(heard) {
            session.addInput(heard)
            audioOutput.setSampleBufferDelegate(self, queue: frameQueue)
            if !session.outputs.contains(audioOutput), session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }
        } else if session.outputs.contains(audioOutput) {
            session.removeOutput(audioOutput)
        }
        let heard = session.outputs.contains(audioOutput)
        frameQueue.async { self.recordSound = heard }
        if !configured {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: frameQueue)
            if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
            if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
        }
        if let connection = videoOutput.connection(with: .video) {
            // The screen never turns, so frames always stand upright on a phone held upright.
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = front
            }
        }
        session.commitConfiguration()

        configured = true
        device = next
        rotation = AVCaptureDevice.RotationCoordinator(device: next, previewLayer: nil)
        wantedDuration = nil
        wantedISO = nil
        wantedFocus = nil
        wantedWhite = nil
        applyExposure()
        applyFocus()
        applyWhite()

        let format = next.activeFormat
        let shortest = format.minExposureDuration.seconds
        let longest = format.maxExposureDuration.seconds
        let custom = next.isExposureModeSupported(.custom)
        // Anything slower than one frame would make video stutter.
        let slowest = filming ? 1.0 / 30 : longest
        let shutters = custom ? Self.allShutter.filter { $0.1 >= shortest * 0.99 && $0.1 <= slowest * 1.01 } : []
        let isos = custom ? Self.allISO.filter { Float($0) >= format.minISO && Float($0) <= format.maxISO } : []
        let focusable = next.isFocusModeSupported(.locked) && next.isLockingFocusWithCustomLensPositionSupported
        let rawAvailable = bayerFormat() != nil
        let whiteable = next.isWhiteBalanceModeSupported(.locked) && next.isLockingWhiteBalanceWithCustomDeviceGainsSupported
        let light = next.hasTorch
        let flashes = next.hasFlash
        let ultraExists = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil
        DispatchQueue.main.async {
            self.problem = nil
            self.shutterStops = shutters
            self.isoStops = isos
            self.canFocus = focusable
            self.hasRAW = rawAvailable
            self.canWhite = whiteable
            self.hasTorch = light
            self.hasFlash = flashes
            self.hasUltra = ultraExists
            if self.flash == .torch { self.flash = .off }
            for d in Dial.byHand { self.position[d] = 0 }
            self.shareAids()
        }
    }

    private func bayerFormat() -> OSType? {
        photoOutput.availableRawPhotoPixelFormatTypes.first { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
    }

    // MARK: Video

    func setVideo(_ on: Bool) {
        guard on != video, !recording else { return }
        if flash != .off {
            flash = .off
            withDevice { if $0.hasTorch { $0.torchMode = .off } }
        }
        video = on
        // Set before the microphone starts, so a click can't take the audio session from it.
        if on { Clicks.shared.microphone = true }
        manual = false
        dial = .exposure
        shareTape()
        let side = front, wide = ultra
        let change = {
            self.queue.async {
                self.filming = on
                if self.configured { self.configure(front: side, ultra: wide) }
                DispatchQueue.main.async {
                    Clicks.shared.microphone = on
                    Clicks.shared.reclaim()
                }
            }
        }
        if on {
            AVCaptureDevice.requestAccess(for: .audio) { allowed in
                if !allowed {
                    DispatchQueue.main.async { self.notice = "No sound. Allow the microphone in Settings, Clunk" }
                }
                change()
            }
        } else {
            change()
        }
    }

    private func takeAudioSession() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playAndRecord, mode: .videoRecording, options: [.mixWithOthers, .defaultToSpeaker])
        try? audio.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try? audio.setActive(true)
    }

    func toggleRecording() {
        if recording { stopRecording() } else { startRecording() }
    }

    private func startRecording() {
        guard video, problem == nil, !readout.isEmpty else { return }
        recording = true
        recorded = 0
        Clicks.shared.muted = true
        setPunch(1)
        let turnBack = front && !mirror
        frameQueue.async {
            self.flipRecording = turnBack
            self.recordingWanted = true
        }
    }

    func stopRecording() {
        guard recording else { return }
        recording = false
        Clicks.shared.muted = false
        let task = UIApplication.shared.beginBackgroundTask()
        frameQueue.async {
            self.recordingWanted = false
            let recorder = self.recorder
            self.recorder = nil
            guard let recorder else {
                DispatchQueue.main.async {
                    self.notice = "Nothing was recorded. Try again"
                    UIApplication.shared.endBackgroundTask(task)
                }
                return
            }
            recorder.finish { good in self.keep(recorder, good: good, task: task) }
        }
    }

    private func keep(_ recorder: Recorder, good: Bool, task: UIBackgroundTaskIdentifier) {
        guard good else {
            try? FileManager.default.removeItem(at: recorder.url)
            DispatchQueue.main.async {
                self.notice = "That video couldn’t be saved"
                UIApplication.shared.endBackgroundTask(task)
            }
            return
        }
        let thumb = recorder.firstFrame.map { UIImage(cgImage: $0) }
        DispatchQueue.main.async {
            let kept = self.roll.add(movie: recorder.url, thumb: thumb)
            self.lastShot = thumb
            PhotoSaver.save(movie: kept) { problem in
                self.notice = problem ?? "Video saved"
                UIApplication.shared.endBackgroundTask(task)
            }
        }
    }

    private func shareTape() {
        let tape = vintage ? Tape(reel: reel, wear: Float(position[.wear] ?? 5) / 10, date: tapeDate) : nil
        lock.lock()
        sharedOldSound = oldSound
        sharedTape = tape
        lock.unlock()
    }

    // MARK: Turning the phone

    /// Movies, tape effects and the histogram follow the way the phone is held. A movie can't change shape
    /// halfway, so turning is ignored while one records.
    func held(_ hold: Hold) {
        guard !recording else { return }
        lock.lock()
        sharedHold = hold
        lock.unlock()
    }

    // MARK: Lenses and light

    static let maxZoom: CGFloat = 8

    /// The lens button that matches the current zoom.
    var lens: Lens { ultra ? .ultra : zoom >= 1.95 ? .crop : .wide }
    /// True when the zoom sits between lenses.
    var pinched: Bool { abs(zoom - (lens == .crop && !front ? 2 : 1)) > 0.05 }
    var zoomLabel: String {
        let factor = zoom * (ultra ? 0.5 : 1)
        let text = String(format: "%.1f", Double(factor))
        return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text.hasPrefix("0") ? String(text.dropFirst()) : text) + "×"
    }

    /// Every stop on the lens drum, top to bottom. `nil` is the selfie camera.
    var lensStops: [Lens?] { [nil] + Lens.allCases.filter { $0 != .ultra || hasUltra } }

    func use(_ next: Lens?) {
        let side = next == nil, wide = next == .ultra
        let change = side != front || wide != ultra
        if side != front, flash == .torch { setFlash(.off) }
        front = side
        ultra = wide
        setZoom(next == .crop ? 2 : 1)
        if change { queue.async { self.configure(front: side, ultra: wide) } }
    }

    func setZoom(_ value: CGFloat) {
        zoom = min(max(value, 1), Self.maxZoom)
        lock.lock()
        sharedZoom = zoom
        lock.unlock()
    }

    /// The flash settings this camera has. The last one is a steady light: the torch on the back,
    /// or the screen itself for selfies.
    private var flashes: [Flash] {
        Flash.allCases.filter { $0 == .off || ($0 == .torch ? hasTorch || front : hasFlash && !video) }
    }

    func nextFlash() {
        let choices = flashes
        setFlash(choices[((choices.firstIndex(of: flash) ?? 0) + 1) % choices.count])
    }

    /// Slides between off and the flash setting used last. Returns false if this camera has no light.
    func toggleFlash() -> Bool {
        guard flash == .off else {
            setFlash(.off)
            return true
        }
        let choices = flashes.filter { $0 != .off }
        let last = Flash(rawValue: UserDefaults.standard.string(forKey: "flashOn") ?? "") ?? .on
        guard let next = choices.contains(last) ? last : choices.contains(.on) ? Flash.on : choices.last else { return false }
        setFlash(next)
        return true
    }

    private func setFlash(_ next: Flash) {
        flash = next
        UserDefaults.standard.set(next == .torch ? "off" : next.rawValue, forKey: "flash")
        if next != .off { UserDefaults.standard.set(next.rawValue, forKey: "flashOn") }
        let on = next == .torch
        withDevice { if $0.hasTorch, $0.isTorchModeSupported(on ? .on : .off) { $0.torchMode = on ? .on : .off } }
    }

    private func withDevice(_ change: @escaping (AVCaptureDevice) -> Void) {
        queue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            change(d)
            d.unlockForConfiguration()
        }
    }

    // MARK: The wheels

    var dials: [Dial] { (manual ? Dial.byHand : []) + [.exposure] + (vintage ? [.wear] : []) + Dial.finish }

    func setManual(_ on: Bool) {
        manual = on
        if on {
            dial = shutterStops.isEmpty ? .exposure : .shutter
        } else {
            for d in Dial.byHand where position[d] != 0 {
                position[d] = 0
                send(d)
            }
            if !dials.contains(dial) { dial = .exposure }
        }
    }

    /// Moves to a neighbouring look. Returns false at either end of the list.
    func stepLook(_ steps: Int) -> Bool {
        let now = looks.firstIndex { $0.id == lookID } ?? 0
        let next = min(max(now + steps, 0), looks.count - 1)
        guard next != now else { return false }
        lookID = looks[next].id
        return true
    }

    /// Moves to a neighbouring old camera. Returns false at either end of the list.
    func stepReel(_ steps: Int) -> Bool {
        let all = Reel.allCases
        let now = all.firstIndex(of: reel) ?? 0
        let next = min(max(now + steps, 0), all.count - 1)
        guard next != now else { return false }
        reel = all[next]
        return true
    }

    /// The wear dial is named after what it does to the chosen old camera.
    func name(_ d: Dial) -> String { d == .wear ? reel.wearName : d.rawValue }

    func labels(_ d: Dial) -> [String] {
        switch d {
        case .exposure:
            return (-9...9).map { $0 == 0 ? "0" : String(format: "%+.1f", Double($0) / 3) }
        case .shutter: return ["Auto"] + shutterStops.map(\.0)
        case .iso: return ["Auto"] + isoStops.map(String.init)
        case .focus:
            guard canFocus else { return ["Fixed"] }
            let middle: [String] = (1...49).map { "\($0 * 2)" }
            return ["Auto", "Near"] + middle + ["Far"]
        case .white: return ["Auto"] + (canWhite ? Self.whiteStops.map { "\($0)" } : [])
        case .wear: return (0...10).map { "\($0 * 10)%" }
        case .range: return ["Off", "Low", "Medium", "High"]
        case .warmth, .tint: return (-10...10).map { $0 > 0 ? "+\($0)" : "\($0)" }
        case .strength: return (0...20).map { "\($0 * 5)%" }
        case .grain: return (0...10).map(String.init)
        }
    }

    func label(_ d: Dial) -> String {
        let all = labels(d)
        return all[min(max(position[d] ?? 0, 0), all.count - 1)]
    }

    /// Moves a dial. Returns false when it is already at its end stop.
    func turn(_ dial: Dial, _ steps: Int) -> Bool {
        let now = position[dial] ?? 0
        let next = min(max(now + steps, 0), labels(dial).count - 1)
        guard next != now else { return false }
        position[dial] = next
        send(dial)
        return true
    }

    func reset(_ dial: Dial) {
        position[dial] = dial.home
        send(dial)
    }

    private func send(_ d: Dial) {
        let i = position[d] ?? 0
        switch d {
        case .exposure:
            queue.async { self.bias = Float(i - 9) / 3; self.applyExposure() }
        case .shutter:
            let value = i > 0 && i <= shutterStops.count ? shutterStops[i - 1].1 : nil
            queue.async { self.wantedDuration = value; self.applyExposure() }
        case .iso:
            let value = i > 0 && i <= isoStops.count ? Float(isoStops[i - 1]) : nil
            queue.async { self.wantedISO = value; self.applyExposure() }
        case .focus:
            let value = i > 0 ? Float(i - 1) / 50 : nil
            queue.async { self.wantedFocus = value; self.applyFocus() }
            magnify(value != nil)
            shareAids()
        case .white:
            let value = i > 0 && i <= Self.whiteStops.count ? Float(Self.whiteStops[i - 1]) : nil
            queue.async { self.wantedWhite = value; self.applyWhite() }
        case .wear:
            shareTape()
        case .warmth, .tint, .strength, .grain, .range:
            rebuild()
        }
        rememberDials()
    }

    /// Enlarges the viewfinder while the focus knob is moving.
    private func magnify(_ on: Bool) {
        punchReset?.cancel()
        setPunch(on ? 2.5 : 1)
        guard on else { return }
        let item = DispatchWorkItem { [weak self] in self?.setPunch(1) }
        punchReset = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: item)
    }

    private func setPunch(_ value: CGFloat) {
        lock.lock()
        sharedPunch = value
        lock.unlock()
    }

    // MARK: Exposure and focus (on `queue`)

    private func applyExposure() {
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        defer { d.unlockForConfiguration() }
        if wantedDuration == nil && wantedISO == nil {
            if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
            d.setExposureTargetBias(min(max(bias, d.minExposureTargetBias), d.maxExposureTargetBias))
            return
        }
        guard d.isExposureModeSupported(.custom) else { return }
        let nowDuration = d.exposureDuration.seconds
        let nowISO = d.iso
        // Keep the picture equally bright when only one side is set by hand.
        let duration = wantedDuration ?? nowDuration * Double(nowISO / (wantedISO ?? nowISO))
        let iso = wantedISO ?? nowISO * Float(nowDuration / duration)
        setCustom(d, duration: duration, iso: iso)
    }

    private func setCustom(_ d: AVCaptureDevice, duration: Double, iso: Float) {
        let f = d.activeFormat
        var time = CMTime(seconds: duration, preferredTimescale: 1_000_000_000)
        time = CMTimeMaximum(f.minExposureDuration, CMTimeMinimum(time, f.maxExposureDuration))
        d.setExposureModeCustom(duration: time, iso: min(max(iso, f.minISO), f.maxISO), completionHandler: nil)
    }

    private func applyFocus() {
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        defer { d.unlockForConfiguration() }
        if let lensPosition = wantedFocus {
            guard d.isFocusModeSupported(.locked), d.isLockingFocusWithCustomLensPositionSupported else { return }
            d.setFocusModeLocked(lensPosition: min(max(lensPosition, 0), 1), completionHandler: nil)
        } else if d.isFocusModeSupported(.continuousAutoFocus) {
            d.focusMode = .continuousAutoFocus
        }
    }

    private func applyWhite() {
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        defer { d.unlockForConfiguration() }
        if let kelvin = wantedWhite {
            guard d.isWhiteBalanceModeSupported(.locked), d.isLockingWhiteBalanceWithCustomDeviceGainsSupported else { return }
            var gains = d.deviceWhiteBalanceGains(for: .init(temperature: kelvin, tint: 0))
            let top = d.maxWhiteBalanceGain
            gains.redGain = min(max(gains.redGain, 1), top)
            gains.greenGain = min(max(gains.greenGain, 1), top)
            gains.blueGain = min(max(gains.blueGain, 1), top)
            d.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
        } else if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            d.whiteBalanceMode = .continuousAutoWhiteBalance
        }
    }

    /// Reads the light meter, and steers whichever of shutter or ISO is still on Auto.
    private func startMeter() {
        guard meter == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.3, repeating: 0.15)
        timer.setEventHandler { [weak self] in self?.readMeter() }
        timer.resume()
        meter = timer
    }

    private func readMeter() {
        guard let d = device else { return }
        let duration = d.exposureDuration.seconds
        let iso = d.iso
        guard duration > 0, duration.isFinite else { return }
        let offset = d.exposureTargetOffset
        let manual = wantedDuration != nil && wantedISO != nil

        if (wantedDuration == nil) != (wantedISO == nil), !d.isAdjustingExposure {
            let error = bias - offset
            if abs(error) > 0.12, error.isFinite, (try? d.lockForConfiguration()) != nil {
                let step = powf(2, error * 0.5)
                if let fixed = wantedDuration {
                    setCustom(d, duration: fixed, iso: iso * step)
                } else if let fixed = wantedISO {
                    // Slower than 1/10 s is left to you: Auto won't choose a blurry handheld speed.
                    setCustom(d, duration: min(duration * Double(step), 0.1), iso: fixed)
                }
                d.unlockForConfiguration()
            }
        }

        let speed = duration >= 0.28 ? String(format: "%.1fs", duration) : "1/\(Int((1 / duration).rounded()))"
        var now: [Dial: String] = [.shutter: speed, .iso: "\(Int(iso.rounded()))"]
        if d.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
            var gains = d.deviceWhiteBalanceGains
            let top = d.maxWhiteBalanceGain
            gains.redGain = min(max(gains.redGain, 1), top)
            gains.greenGain = min(max(gains.greenGain, 1), top)
            gains.blueGain = min(max(gains.blueGain, 1), top)
            let kelvin = d.temperatureAndTintValues(for: gains).temperature
            if kelvin.isFinite { now[.white] = "\(Int((kelvin / 50).rounded()) * 50)" }
        }
        let text = "\(speed)   ISO \(Int(iso.rounded()))"
        let note = manual ? String(format: "Meter %+.1f", offset) : nil
        DispatchQueue.main.async {
            if self.readout != text { self.readout = text }
            if self.live != now { self.live = now }
            if self.meterNote != note { self.meterNote = note }
        }
    }

    /// Focuses and meters on a tapped spot. `point` is 0...1 across the visible viewfinder, from the top left.
    func aim(at point: CGPoint) {
        // Undo the crop to get back to the full camera frame.
        let full: CGFloat = video ? 9.0 / 16 : 3.0 / 4
        let shape = ratioValue
        var w: CGFloat = 1
        var h: CGFloat = 1
        if full > shape { w = shape / full } else { h = full / shape }
        var x = 0.5 + (point.x - 0.5) * w / zoom
        let y = 0.5 + (point.y - 0.5) * h / zoom
        if front { x = 1 - x }
        // Focus points use the sensor's own axes, a quarter turn from the frame.
        let spot = CGPoint(x: y, y: 1 - x)
        withDevice { d in
            if self.wantedFocus == nil, d.isFocusPointOfInterestSupported, d.isFocusModeSupported(.continuousAutoFocus) {
                d.focusPointOfInterest = spot
                d.focusMode = .continuousAutoFocus
            }
            if d.isExposurePointOfInterestSupported {
                d.exposurePointOfInterest = spot
                if self.wantedDuration == nil, self.wantedISO == nil, d.isExposureModeSupported(.continuousAutoExposure) {
                    d.exposureMode = .continuousAutoExposure
                }
            }
        }
    }

    // MARK: Looks

    private func rebuild() {
        var edit = Edit()
        edit.look = lookID
        edit.warmth = Float((position[.warmth] ?? 10) - 10) / 10
        edit.tint = Float((position[.tint] ?? 10) - 10) / 10
        edit.strength = Float(position[.strength] ?? 20) / 20
        edit.grain = Float(position[.grain] ?? 2) / 10
        edit.range = position[.range] ?? 0
        edit.ratio = ratioValue
        edit.stamp = stamp
        baker.async {
            let recipe = Recipe(edit)
            self.lock.lock()
            self.sharedRecipe = recipe
            self.lock.unlock()
        }
    }

    private func shareAids() {
        let aids = Aids(zebra: zebra, peaking: peaking && (position[.focus] ?? 0) > 0, histogram: histogram)
        lock.lock()
        sharedAids = aids
        lock.unlock()
    }

    private func current() -> (recipe: Recipe?, punch: CGFloat, aids: Aids) {
        lock.lock()
        defer { lock.unlock() }
        var recipe = sharedRecipe
        recipe?.edit.zoom = sharedZoom
        return (recipe, sharedPunch, sharedAids)
    }

    func loadLUT(_ url: URL) {
        guard let id = LUTLibrary.shared.add(url) else {
            notice = "That isn’t a 3D .cube file Clunk can read"
            return
        }
        looks = Look.all + LUTLibrary.shared.ids.map(Look.find)
        lookID = id
        notice = "LUT loaded"
    }

    func removeLUT(_ id: String) {
        LUTLibrary.shared.remove(id)
        looks.removeAll { $0.id == id }
        if lookID == id { lookID = "plain" }
    }

    // MARK: Taking the photo

    func shoot() {
        guard var recipe = current().recipe else { return }
        // The selfie viewfinder is always a mirror. The photo can match it or show you as others see you.
        recipe.edit.flip = front && mirror
        let keepRAW = raw
        let natural = self.natural
        let heic = self.heic
        let flashMode: AVCaptureDevice.FlashMode = flash == .on ? .on : flash == .auto ? .auto : .off
        let shot = recipe
        queue.async {
            guard self.session.isRunning, let connection = self.photoOutput.connection(with: .video) else { return }
            if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture,
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            let jpeg: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.jpeg]
            let settings: AVCapturePhotoSettings
            let rawFormat = keepRAW || natural ? self.bayerFormat() : nil
            if let rawFormat {
                settings = AVCapturePhotoSettings(rawPixelFormatType: rawFormat, processedFormat: jpeg)
            } else {
                settings = AVCapturePhotoSettings(format: jpeg)
            }
            // RAW and hand-set exposures skip multi-frame processing, so you get the exposure you dialled.
            let byHand = self.wantedDuration != nil || self.wantedISO != nil
            settings.photoQualityPrioritization = rawFormat != nil || byHand ? .speed : .balanced
            if self.photoOutput.supportedFlashModes.contains(flashMode) { settings.flashMode = flashMode }

            let id = settings.uniqueID
            let job = PhotoJob { photo, dng in
                self.queue.async { self.jobs[id] = nil }
                self.finish(photo: photo, dng: dng, recipe: shot, natural: natural && dng != nil, heic: heic,
                            keepRAW: keepRAW && rawFormat != nil)
            }
            self.jobs[id] = job
            self.photoOutput.capturePhoto(with: settings, delegate: job)
        }
    }

    private func finish(photo: Data?, dng: Data?, recipe: Recipe, natural: Bool, heic: Bool, keepRAW: Bool) {
        work.async {
            let date = Date()
            guard let photo, let done = Grader.develop(photo: photo, dng: dng, natural: natural, recipe: recipe,
                                                       heic: heic, date: date) else {
                DispatchQueue.main.async { self.notice = "That one didn’t take. Try again" }
                return
            }
            let thumb = UIImage(data: done)?.preparingThumbnail(of: Roll.fit(done, side: 900))
            DispatchQueue.main.async { self.lastShot = thumb }
            self.roll.add(photo: photo, dng: natural ? dng : nil, thumb: thumb, edit: recipe.edit, natural: natural, date: date)
            PhotoSaver.save(done, dng: keepRAW ? dng : nil) { problem in
                if let problem {
                    self.notice = problem
                } else if keepRAW {
                    self.notice = dng == nil ? "Saved, but without the RAW file" : "Saved photo and RAW"
                }
            }
        }
    }
}

/// Adds finished pictures to Photos. If Photos refuses one, simpler versions of it are tried before giving up.
enum PhotoSaver {
    /// Where the last refusal is kept, for Settings to show.
    static let problemKey = "saveProblem"
    /// `ready` gets the picture into shape and returns the change to make, or nil if it can't.
    /// Photos must never be asked for an empty change: with add-only permission, iOS closes the app.
    private typealias Attempt = (name: String, note: String?, ready: () -> (() -> Void)?)

    /// Calls `done` on the main thread, with a message if something went wrong.
    static func save(movie: URL, done: @escaping (String?) -> Void) {
        run([("video", nil, { return { PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: movie, options: nil) } })], done)
    }

    static func save(_ picture: Data, dng: Data?, done: @escaping (String?) -> Void) {
        // Files with a proper ending leave Photos nothing to guess about the format.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let heic = picture.dropFirst(4).prefix(4).elementsEqual("ftyp".utf8)
        let file = folder.appendingPathComponent(heic ? "Clunk.heic" : "Clunk.jpg")
        let rawFile = folder.appendingPathComponent("Clunk.dng")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? picture.write(to: file)
        try? dng?.write(to: rawFile)

        var attempts: [Attempt] = []
        if dng != nil {
            attempts.append(("photo and RAW", nil, {
                return {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, fileURL: file, options: nil)
                    request.addResource(with: .alternatePhoto, fileURL: rawFile, options: nil)
                }
            }))
        }
        let note = dng == nil ? nil : "Saved, but without the RAW file"
        attempts.append(("photo", note, { return { PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: file, options: nil) } }))
        attempts.append(("plain photo", note, {
            // Encoded afresh, with none of the camera's notes.
            guard let plain = UIImage(data: picture)?.jpegData(compressionQuality: 0.94) else { return nil }
            return { PHAssetCreationRequest.forAsset().addResource(with: .photo, data: plain, options: nil) }
        }))
        run(attempts) { problem in
            try? FileManager.default.removeItem(at: folder)
            done(problem)
        }
    }

    private static func run(_ attempts: [Attempt], _ done: @escaping (String?) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                finish("Not saved. Allow Photos in Settings, Clunk", log: "no permission (\(status.rawValue))", done)
                return
            }
            attempt(attempts, log: [], done)
        }
    }

    private static func attempt(_ attempts: [Attempt], log: [String], _ done: @escaping (String?) -> Void) {
        guard let now = attempts.first else {
            let codes = log.first.map { " (\($0))" } ?? ""
            finish("Photos refused that one\(codes)", log: log.joined(separator: "\n"), done)
            return
        }
        func next(_ line: String) {
            NSLog("Clunk save failed, %@", line)
            attempt(Array(attempts.dropFirst()), log: log + [line], done)
        }
        guard let change = now.ready() else { return next("\(now.name): unreadable") }
        PHPhotoLibrary.shared().performChanges(change) { saved, error in
            if saved {
                finish(now.note, log: log.isEmpty ? nil : log.joined(separator: "\n") + "\nsaved as \(now.name)", done)
            } else {
                let why = error as NSError?
                next("\(now.name): \(why?.domain ?? "no reason") \(why?.code ?? 0)")
            }
        }
    }

    private static func finish(_ message: String?, log: String?, _ done: @escaping (String?) -> Void) {
        DispatchQueue.main.async {
            UserDefaults.standard.set(log, forKey: problemKey)
            done(message)
        }
    }
}

/// The camera screen stays fixed like a real camera body. Only the gallery and settings turn with the phone.
enum ScreenLock {
    private(set) static var allowed: UIInterfaceOrientationMask = .portrait

    static func free(_ on: Bool) {
        allowed = on ? .allButUpsideDown : .portrait
        refresh()
    }

    private static func refresh() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                var top = window.rootViewController
                while let now = top {
                    now.setNeedsUpdateOfSupportedInterfaceOrientations()
                    top = now.presentedViewController
                }
            }
            if allowed == .portrait { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) }
        }
    }
}

extension Camera: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            lock.lock()
            let reel = sharedOldSound ? sharedTape?.reel ?? .clean : .clean
            lock.unlock()
            recorder?.add(sound: sampleBuffer, as: reel)
            return
        }
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let (recipe, punch, aids) = current()
        guard let recipe else { return }
        lock.lock()
        let tape = sharedTape
        let hold = sharedHold
        lock.unlock()
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if let rate = tape?.reel.rate {
            // Film takes fewer pictures a second, so let the others go by.
            let beat = Int(time.seconds * rate)
            guard beat != lastBeat else { return }
            lastBeat = beat
        }
        let base = Grader.shape(Grader.stand(CIImage(cvPixelBuffer: buffer), hold), recipe.edit, punch: recordingWanted ? 1 : punch)
        var clean = Grader.grade(base, recipe)

        // The selfie viewfinder stays a mirror even when the movie isn't one.
        var movie = clean
        if recordingWanted, flipRecording {
            movie = clean.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -clean.extent.width, y: 0))
        }
        func play(_ image: CIImage, on projector: Projector) -> CIImage {
            tape.map { projector.play(image, $0, time: time.seconds, date: Date()) } ?? image
        }
        clean = play(clean, on: screenProjector)
        var shown = clean
        if recordingWanted {
            let kept = record(flipRecording ? play(movie, on: movieProjector) : clean, at: time)
            if let kept, !flipRecording, kept.extent.size == clean.extent.size { shown = kept }
        }
        shown = Grader.lay(Grader.draw(aids, on: shown, base: base), hold)

        frameCount += 1
        if aids.histogram > 0, frameCount % 6 == 0 {
            let lists = Grader.histogram(clean, mono: aids.histogram == 2)
            DispatchQueue.main.async { self.scope.lists = lists }
        }
        DispatchQueue.main.async { self.onFrame?(shown) }
    }

    private func record(_ image: CIImage, at time: CMTime) -> CIImage? {
        if recorder == nil {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            recorder = Recorder(url: url, like: image.extent.size, sound: recordSound)
        }
        guard let recorder, !recorder.failed else {
            recordingWanted = false
            DispatchQueue.main.async { self.stopRecording() }
            return nil
        }
        let kept = recorder.add(image, at: time)
        let seconds = Int(recorder.seconds)
        DispatchQueue.main.async { if self.recording, self.recorded != seconds { self.recorded = seconds } }
        return kept
    }
}

/// Collects the JPEG and DNG halves of one press of the shutter.
private final class PhotoJob: NSObject, AVCapturePhotoCaptureDelegate {
    private var jpeg: Data?
    private var dng: Data?
    private let done: (Data?, Data?) -> Void

    init(done: @escaping (Data?, Data?) -> Void) {
        self.done = done
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else { return }
        if photo.isRawPhoto { dng = data } else { jpeg = data }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        done(jpeg, dng)
    }
}
