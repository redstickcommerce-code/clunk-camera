import AVFoundation
import CoreImage
import Photos
import SwiftUI

enum Dial: String, CaseIterable, Identifiable {
    case exposure = "Exposure", shutter = "Shutter", iso = "ISO", focus = "Focus"
    case warmth = "Warmth", strength = "Strength", grain = "Grain"
    var id: String { rawValue }
    var home: Int {
        switch self {
        case .exposure: return 9
        case .warmth: return 10
        case .strength: return 20
        case .grain: return 2
        case .shutter, .iso, .focus: return 0
        }
    }
}

enum Lens: String, CaseIterable, Identifiable {
    case ultra = ".5", wide = "1×", crop = "2×"
    var id: String { rawValue }
}

final class Camera: NSObject, ObservableObject {
    // MARK: What the screen shows

    @Published var problem: String?
    @Published var notice: String?
    @Published var dial: Dial = .exposure
    @Published private(set) var position: [Dial: Int] = Dictionary(uniqueKeysWithValues: Dial.allCases.map { ($0, $0.home) })
    @Published private(set) var shutterStops: [(String, Double)] = []
    @Published private(set) var isoStops: [Int] = []
    @Published private(set) var canFocus = false
    @Published private(set) var hasRAW = false
    @Published private(set) var hasTorch = false
    @Published private(set) var hasUltra = false
    @Published private(set) var torch = false
    @Published private(set) var lens: Lens = .wide
    @Published private(set) var front = false
    @Published private(set) var readout = ""
    @Published private(set) var lastShot: UIImage?
    @Published private(set) var lutName: String?

    @Published var lookID: String = UserDefaults.standard.string(forKey: "look") ?? "porch" {
        didSet { UserDefaults.standard.set(lookID, forKey: "look"); rebuild() }
    }
    @Published var ratio: String = UserDefaults.standard.string(forKey: "ratio") ?? "3:4" {
        didSet { UserDefaults.standard.set(ratio, forKey: "ratio"); rebuild() }
    }
    @Published var raw: Bool = UserDefaults.standard.bool(forKey: "raw") {
        didSet { UserDefaults.standard.set(raw, forKey: "raw") }
    }
    @Published var stamp: Bool = UserDefaults.standard.bool(forKey: "stamp") {
        didSet { UserDefaults.standard.set(stamp, forKey: "stamp"); rebuild() }
    }

    static let ratios: [(String, CGFloat)] = [("3:4", 3.0 / 4), ("1:1", 1), ("9:16", 9.0 / 16)]
    var ratioValue: CGFloat { Self.ratios.first { $0.0 == ratio }?.1 ?? 0.75 }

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

    // MARK: Picture recipe, shared between queues

    private let frameQueue = DispatchQueue(label: "clunk.frames", qos: .userInteractive)
    private let work = DispatchQueue(label: "clunk.develop", qos: .userInitiated)
    private let lock = NSLock()
    private var sharedRecipe: Recipe?
    private var sharedPunch: CGFloat = 1
    private var lut: LUT?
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

    private static var lutFile: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("my.cube")
    }

    override init() {
        super.init()
        if let text = try? String(contentsOf: Self.lutFile, encoding: .utf8), let saved = LUT(text: text) {
            lut = saved
            lutName = UserDefaults.standard.string(forKey: "lutName") ?? "Loaded"
        } else if lookID == Look.lutID {
            lookID = "plain"
        }
        rebuild()
    }

    // MARK: Starting and stopping

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            guard allowed else {
                DispatchQueue.main.async { self.problem = "Clunk needs the camera. Turn it on in Settings, Clunk, Camera." }
                return
            }
            self.queue.async {
                if !self.configured { self.configure(front: false, ultra: false) }
                guard self.configured else { return }
                if !self.session.isRunning { self.session.startRunning() }
                self.startMeter()
            }
        }
    }

    func stop() {
        queue.async {
            self.meter?.cancel()
            self.meter = nil
            if self.session.isRunning { self.session.stopRunning() }
        }
        torch = false
    }

    private func configure(front: Bool, ultra: Bool) {
        let side: AVCaptureDevice.Position = front ? .front : .back
        let kind: AVCaptureDevice.DeviceType = ultra ? .builtInUltraWideCamera : .builtInWideAngleCamera
        guard let next = AVCaptureDevice.default(kind, for: .video, position: side),
              let input = try? AVCaptureDeviceInput(device: next) else {
            DispatchQueue.main.async { self.problem = "This camera isn’t available." }
            return
        }
        session.beginConfiguration()
        session.sessionPreset = .photo
        for old in session.inputs { session.removeInput(old) }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            DispatchQueue.main.async { self.problem = "The camera couldn’t start." }
            return
        }
        session.addInput(input)
        if !configured {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: frameQueue)
            if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
            if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
        }
        if let connection = videoOutput.connection(with: .video) {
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
        applyExposure()
        applyFocus()

        let format = next.activeFormat
        let shortest = format.minExposureDuration.seconds
        let longest = format.maxExposureDuration.seconds
        let custom = next.isExposureModeSupported(.custom)
        let shutters = custom ? Self.allShutter.filter { $0.1 >= shortest * 0.99 && $0.1 <= longest * 1.01 } : []
        let isos = custom ? Self.allISO.filter { Float($0) >= format.minISO && Float($0) <= format.maxISO } : []
        let focusable = next.isFocusModeSupported(.locked) && next.isLockingFocusWithCustomLensPositionSupported
        let rawAvailable = bayerFormat() != nil
        let light = next.hasTorch
        let ultraExists = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil
        DispatchQueue.main.async {
            self.problem = nil
            self.shutterStops = shutters
            self.isoStops = isos
            self.canFocus = focusable
            self.hasRAW = rawAvailable
            self.hasTorch = light
            self.hasUltra = ultraExists
            self.torch = false
            for d in [Dial.shutter, .iso, .focus] { self.position[d] = 0 }
        }
    }

    private func bayerFormat() -> OSType? {
        photoOutput.availableRawPhotoPixelFormatTypes.first { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
    }

    // MARK: Lenses and light

    func choose(_ next: Lens) {
        let wasUltra = lens == .ultra
        lens = next
        rebuild()
        if wasUltra != (next == .ultra) {
            queue.async { self.configure(front: false, ultra: next == .ultra) }
        }
    }

    func flip() {
        front.toggle()
        lens = .wide
        rebuild()
        let side = front
        queue.async { self.configure(front: side, ultra: false) }
    }

    func toggleTorch() {
        torch.toggle()
        let on = torch
        withDevice { if $0.hasTorch, $0.isTorchModeSupported(on ? .on : .off) { $0.torchMode = on ? .on : .off } }
    }

    private func withDevice(_ change: @escaping (AVCaptureDevice) -> Void) {
        queue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            change(d)
            d.unlockForConfiguration()
        }
    }

    // MARK: The knob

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
        case .warmth: return (-10...10).map { $0 > 0 ? "+\($0)" : "\($0)" }
        case .strength: return (0...20).map { "\($0 * 5)%" }
        case .grain: return (0...10).map(String.init)
        }
    }

    func label(_ d: Dial) -> String {
        let all = labels(d)
        return all[min(max(position[d] ?? 0, 0), all.count - 1)]
    }

    /// Moves the current dial. Returns false when it is already at its end stop.
    func turn(_ steps: Int) -> Bool {
        let now = position[dial] ?? 0
        let next = min(max(now + steps, 0), labels(dial).count - 1)
        guard next != now else { return false }
        position[dial] = next
        send(dial)
        return true
    }

    func reset() {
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
        case .warmth, .strength, .grain:
            rebuild()
        }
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
        var text = "\(speed)   ISO \(Int(iso.rounded()))"
        if manual { text += String(format: "   Meter %+.1f", offset) }
        DispatchQueue.main.async { if self.readout != text { self.readout = text } }
    }

    /// Focuses and meters on a tapped spot. `point` is 0...1 across the visible viewfinder, from the top left.
    func aim(at point: CGPoint) {
        guard let recipe = currentRecipe().0 else { return }
        // Undo the crop to get back to the full 3:4 frame.
        let full: CGFloat = 0.75
        var w: CGFloat = 1
        var h: CGFloat = 1
        if full > recipe.ratio { w = recipe.ratio / full } else { h = full / recipe.ratio }
        let x = 0.5 + (point.x - 0.5) * w / recipe.zoom
        let y = 0.5 + (point.y - 0.5) * h / recipe.zoom
        let spot = CGPoint(x: y, y: front ? x : 1 - x)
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
        let look = Look.all.first { $0.id == lookID } ?? Look.all[0]
        let warmth = Float((position[.warmth] ?? 10) - 10) / 10
        let strength = Float(position[.strength] ?? 20) / 20
        let grain = Float(position[.grain] ?? 2) / 10
        let ratio = ratioValue
        let zoom: CGFloat = lens == .crop ? 2 : 1
        let stamp = self.stamp
        let lut = self.lut
        work.async {
            let cube = Cube.bake(look: look, lut: lut, warmth: warmth, strength: strength)
            let recipe = Recipe(cube: cube, vignette: look.vignette * strength, grain: grain, ratio: ratio, zoom: zoom, stamp: stamp)
            self.lock.lock()
            self.sharedRecipe = recipe
            self.lock.unlock()
        }
    }

    private func currentRecipe() -> (Recipe?, CGFloat) {
        lock.lock()
        defer { lock.unlock() }
        return (sharedRecipe, sharedPunch)
    }

    func loadLUT(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8), let loaded = LUT(text: text) else {
            notice = "That isn’t a 3D .cube file Clunk can read"
            return
        }
        try? text.write(to: Self.lutFile, atomically: true, encoding: .utf8)
        UserDefaults.standard.set(url.lastPathComponent, forKey: "lutName")
        lut = loaded
        lutName = url.lastPathComponent
        lookID = Look.lutID
        notice = "LUT loaded"
    }

    // MARK: Taking the photo

    func shoot() {
        guard let recipe = currentRecipe().0 else { return }
        let wantsRAW = raw
        let mirror = front
        queue.async {
            guard self.session.isRunning, let connection = self.photoOutput.connection(with: .video) else { return }
            if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture,
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            let jpeg: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.jpeg]
            let settings: AVCapturePhotoSettings
            let rawFormat = wantsRAW ? self.bayerFormat() : nil
            if let rawFormat {
                settings = AVCapturePhotoSettings(rawPixelFormatType: rawFormat, processedFormat: jpeg)
            } else {
                settings = AVCapturePhotoSettings(format: jpeg)
            }
            // RAW and hand-set exposures skip multi-frame processing, so you get the exposure you dialled.
            let byHand = self.wantedDuration != nil || self.wantedISO != nil
            settings.photoQualityPrioritization = rawFormat != nil || byHand ? .speed : .balanced

            let id = settings.uniqueID
            let job = PhotoJob { jpeg, dng in
                self.queue.async { self.jobs[id] = nil }
                self.finish(jpeg: jpeg, dng: dng, recipe: recipe, mirror: mirror, wantedRAW: rawFormat != nil)
            }
            self.jobs[id] = job
            self.photoOutput.capturePhoto(with: settings, delegate: job)
        }
    }

    private func finish(jpeg: Data?, dng: Data?, recipe: Recipe, mirror: Bool, wantedRAW: Bool) {
        work.async {
            guard let jpeg, let done = Grader.develop(jpeg, recipe: recipe, mirror: mirror) else {
                DispatchQueue.main.async { self.notice = "That one didn’t take. Try again" }
                return
            }
            let thumb = UIImage(data: done)?.preparingThumbnail(of: CGSize(width: 240, height: 240))
            DispatchQueue.main.async { self.lastShot = thumb }
            self.save(done, dng: dng, wantedRAW: wantedRAW)
        }
    }

    private func save(_ jpeg: Data, dng: Data?, wantedRAW: Bool) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { self.notice = "Not saved. Allow Photos in Settings, Clunk" }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: jpeg, options: nil)
                if let dng {
                    let options = PHAssetResourceCreationOptions()
                    options.uniformTypeIdentifier = "com.adobe.raw-image"
                    request.addResource(with: .alternatePhoto, data: dng, options: options)
                }
            } completionHandler: { saved, _ in
                DispatchQueue.main.async {
                    if !saved {
                        self.notice = "Photos couldn’t save that one"
                    } else if wantedRAW {
                        self.notice = dng == nil ? "Saved, but without the RAW file" : "Saved photo and RAW"
                    }
                }
            }
        }
    }
}

extension Camera: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let (recipe, punch) = currentRecipe()
        guard let recipe else { return }
        let image = Grader.apply(recipe, to: CIImage(cvPixelBuffer: buffer), punch: punch)
        DispatchQueue.main.async { self.onFrame?(image) }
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
