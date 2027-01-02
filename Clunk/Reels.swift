import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// The old cameras a movie can look like it came from.
enum Reel: String, CaseIterable, Identifiable {
    case clean = "Clean", vhs = "VHS", super8 = "Super 8", miniDV = "MiniDV", tube = "Tube TV"
    var id: String { rawValue }

    /// What the wear dial does for this one.
    var wearName: String {
        switch self {
        case .clean, .vhs: return "Tape wear"
        case .super8: return "Film wear"
        case .miniDV: return "Glitches"
        case .tube: return "Trails"
        }
    }

    /// Only camcorders wrote the date on the picture.
    var hasDate: Bool { self == .vhs || self == .miniDV }

    /// Pictures a second, if fewer than the camera gives.
    var rate: Double? { self == .super8 ? 18 : nil }
}

/// Plays frames through an old camera. Remembers the light trails between frames, so give each stream
/// of frames its own projector, and use it from one queue only.
final class Projector {
    private var trail: CIImage?
    private var trailTime = 0.0
    private var pool: CVPixelBufferPool?
    private var poolSize = CGSize.zero

    func play(_ picture: CIImage, _ tape: Tape, time: Double, date: Date) -> CIImage {
        let image: CIImage
        switch tape.reel {
        case .clean: return picture
        case .vhs: image = VHS.play(picture, tape, time: time)
        case .super8: image = Super8.play(picture, tape, time: time)
        case .miniDV: image = MiniDV.play(picture, tape, time: time)
        case .tube: image = Tube.play(picture, tape, glow: glow(picture, tape, time: time))
        }
        if tape.reel != .tube { trail = nil }
        return tape.date && tape.reel.hasDate ? VHS.dated(image, date) : image
    }

    /// Bright spots, and where they have just been, as a small picture with its corner at zero.
    private func glow(_ picture: CIImage, _ tape: Tape, time: Double) -> CIImage? {
        let area = picture.extent
        let shrink = 270 / min(area.width, area.height)
        let size = CGSize(width: (area.width * shrink).rounded(), height: (area.height * shrink).rounded())
        let bounds = CGRect(origin: .zero, size: size)
        if pool == nil || poolSize != size {
            // Zooming changes the size by a pixel or two, so keep the trail and only change what it's drawn into.
            let wanted: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ]
            pool = nil
            CVPixelBufferPoolCreate(nil, nil, wanted as CFDictionary, &pool)
            poolSize = size
        }

        let small = picture.transformed(by: CGAffineTransform(translationX: -area.minX, y: -area.minY))
            .transformed(by: CGAffineTransform(scaleX: size.width / area.width, y: size.height / area.height), highQualityDownsample: true)
        var bright = Film.highlights(small, above: 0.6).cropped(to: bounds)

        let gap = time - trailTime
        if let trail, gap > 0, gap < 0.5, abs(trail.extent.width - size.width) < 8, abs(trail.extent.height - size.height) < 8 {
            // Blue fades first and red last, so a white light leaves a tail that turns orange.
            let half = 0.05 + 0.3 * Double(min(max(tape.wear, 0), 1))
            func left(_ share: Double) -> CGFloat { CGFloat(pow(0.5, gap / (half * share))) }
            let fade = CIFilter.colorMatrix()
            fade.inputImage = trail
            fade.rVector = CIVector(x: left(1), y: 0, z: 0, w: 0)
            fade.gVector = CIVector(x: 0, y: left(0.7), z: 0, w: 0)
            fade.bVector = CIVector(x: 0, y: 0, z: left(0.5), w: 0)
            // Without a small push, rounding would leave the faintest light there for ever.
            fade.biasVector = CIVector(x: -0.002, y: -0.002, z: -0.002, w: 0)
            let both = CIFilter.maximumCompositing()
            both.inputImage = bright
            both.backgroundImage = fade.outputImage?.composited(over: CIImage(color: .black)).cropped(to: bounds)
            bright = both.outputImage?.cropped(to: bounds) ?? bright
        }

        guard let pool else { return bright }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let buffer = made else { return bright }
        Grader.context.render(bright, to: buffer, bounds: bounds, colorSpace: Grader.sRGB)
        let stored = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: Grader.sRGB])
        trail = stored
        trailTime = time
        return stored
    }
}

/// Small pieces the old cameras share.
enum Film {
    /// A number in 0..<1 that is always the same for the same step, so a wobble can be worked out instead of stored.
    static func chance(_ step: Int, _ salt: Int) -> CGFloat {
        var x = UInt64(bitPattern: Int64(step)) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(bitPattern: Int64(salt)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return CGFloat(x % 100_000) / 100_000
    }

    static func blur(_ image: CIImage, _ radius: CGFloat) -> CIImage {
        let f = CIFilter.gaussianBlur()
        f.inputImage = image.clampedToExtent()
        f.radius = Float(radius)
        return f.outputImage?.cropped(to: image.extent) ?? image
    }

    static func tone(_ image: CIImage, saturation: Float, contrast: Float, brightness: Float) -> CIImage {
        let f = CIFilter.colorControls()
        f.inputImage = image
        f.saturation = saturation
        f.contrast = contrast
        f.brightness = brightness
        return f.outputImage ?? image
    }

    /// Multiplies each colour, then adds to it.
    static func tint(_ image: CIImage, _ gain: (CGFloat, CGFloat, CGFloat), lift: (CGFloat, CGFloat, CGFloat) = (0, 0, 0)) -> CIImage {
        let f = CIFilter.colorMatrix()
        f.inputImage = image
        f.rVector = CIVector(x: gain.0, y: 0, z: 0, w: 0)
        f.gVector = CIVector(x: 0, y: gain.1, z: 0, w: 0)
        f.bVector = CIVector(x: 0, y: 0, z: gain.2, w: 0)
        f.biasVector = CIVector(x: lift.0, y: lift.1, z: lift.2, w: 0)
        return f.outputImage ?? image
    }

    /// White where the picture is brighter than `level`, and black elsewhere, with a soft step between.
    static func highlights(_ image: CIImage, above level: CGFloat) -> CIImage {
        let gain = 1 / (1 - level)
        let f = CIFilter.colorMatrix()
        let weights = CIVector(x: 0.2126 * gain, y: 0.7152 * gain, z: 0.0722 * gain, w: 0)
        f.inputImage = image
        f.rVector = weights
        f.gVector = weights
        f.bVector = weights
        f.biasVector = CIVector(x: -level * gain, y: -level * gain, z: -level * gain, w: 0)
        return clamp(f.outputImage ?? image)
    }

    static func clamp(_ image: CIImage) -> CIImage {
        let f = CIFilter.colorClamp()
        f.inputImage = image
        f.minComponents = CIVector(x: 0, y: 0, z: 0, w: 0)
        f.maxComponents = CIVector(x: 1, y: 1, z: 1, w: 1)
        return f.outputImage ?? image
    }

    /// Adds light, as a second exposure would.
    static func screen(_ light: CIImage?, over image: CIImage) -> CIImage {
        let f = CIFilter.screenBlendMode()
        f.inputImage = light?.cropped(to: image.extent)
        f.backgroundImage = image
        return f.outputImage?.cropped(to: image.extent) ?? image
    }

    static func vignette(_ image: CIImage, _ amount: Float) -> CIImage {
        let e = image.extent
        let f = CIFilter.vignetteEffect()
        f.inputImage = image
        f.center = CGPoint(x: e.midX, y: e.midY)
        f.radius = Float(hypot(e.width, e.height) / 2)
        f.intensity = amount
        f.falloff = 0.5
        return f.outputImage?.cropped(to: e) ?? image
    }
}

/// Home movies on a small film reel: warm, grainy and never quite still.
enum Super8 {
    static func play(_ picture: CIImage, _ tape: Tape, time: Double) -> CIImage {
        let area = picture.extent
        let unit = min(area.width, area.height) / 1080
        let wear = CGFloat(min(max(tape.wear, 0), 1))
        let step = Int(time * 18)

        // The film never sits in quite the same place twice, and now and then it jumps.
        let jump: CGFloat = Film.chance(step, 3) < 0.015 + 0.03 * wear ? 14 : 0
        let dx = (Film.chance(step, 1) - 0.5) * (3 + 4 * wear) * unit
        let dy = ((Film.chance(step, 2) - 0.5) * (5 + 7 * wear) + jump) * unit
        let weave = CGAffineTransform(translationX: area.midX + dx, y: area.midY + dy).scaledBy(x: 1.03, y: 1.03)
            .translatedBy(x: -area.midX, y: -area.midY)
        var image = Film.blur(picture.clampedToExtent().transformed(by: weave).cropped(to: area), 1.7 * unit)

        // Faded dye: strong reds and yellows, weak blues, and blacks that have gone brown.
        image = Film.tone(image, saturation: Float(1.12 - 0.3 * wear), contrast: 1.06, brightness: 0)
        image = Film.tint(image, (1.1, 0.97, 0.78 - 0.1 * wear), lift: (0.012 + 0.016 * wear, 0.006 + 0.006 * wear, 0.004))
        let flicker = CIFilter.exposureAdjust()
        flicker.inputImage = image
        flicker.ev = Float((Film.chance(step, 4) - 0.5) * (0.12 + 0.3 * wear))
        image = Film.clamp(flicker.outputImage ?? image)

        image = VHS.snow(image, size: CGSize(width: 2.6 * unit, height: 2.6 * unit), amount: 0.2 + 0.16 * wear)
        image = leak(image, wear: wear, time: time)
        image = dirt(image, unit: unit, wear: wear, step: step)
        image = Film.vignette(image, 0.45)
        return gate(image, unit: unit)
    }

    /// Light that crept into the camera: an orange glow drifting along one side.
    private static func leak(_ image: CIImage, wear: CGFloat, time: Double) -> CIImage {
        let cycle = 12 - 6 * Double(wear)
        let turn = Int(time / cycle)
        let phase = time.truncatingRemainder(dividingBy: cycle) / 2.2
        guard phase < 1 else { return image }
        let e = image.extent
        let strength = CGFloat(sin(phase * .pi)) * (0.75 + 0.25 * wear)
        let left = Film.chance(turn, 5) < 0.5
        let f = CIFilter.radialGradient()
        let up: CGFloat = 0.2 + 0.6 * Film.chance(turn, 6) + 0.15 * CGFloat(phase)
        f.center = CGPoint(x: left ? e.minX : e.maxX, y: e.minY + e.height * up)
        f.radius0 = 0
        f.radius1 = Float(min(e.width, e.height) * 0.62)
        f.color0 = CIColor(red: strength, green: strength * 0.64, blue: strength * 0.3)
        f.color1 = CIColor(red: 0, green: 0, blue: 0)
        // Falls away gently, so the glow has no visible rim.
        let soft = CIFilter.gammaAdjust()
        soft.inputImage = f.outputImage
        soft.power = 2.2
        return Film.screen(soft.outputImage, over: image)
    }

    private static func dirt(_ image: CIImage, unit: CGFloat, wear: CGFloat, step: Int) -> CIImage {
        let e = image.extent
        var out = image
        // A scratch runs along the film, so it stays for a while and only shivers.
        for lane in 0..<3 {
            let spell = step / (14 + lane * 9)
            guard Film.chance(spell, 20 + lane) < 0.08 + 0.5 * wear else { continue }
            let place: CGFloat = 0.08 + 0.84 * Film.chance(spell, 30 + lane)
            let shiver: CGFloat = (Film.chance(step, 40 + lane) - 0.5) * 4 * unit
            let thick: CGFloat = max((1 + 1.5 * Film.chance(spell, 50 + lane)) * unit, 1)
            let line = CGRect(x: e.minX + e.width * place + shiver, y: e.minY, width: thick, height: e.height)
            let pale = CIColor(red: 0.95, green: 1, blue: 0.8, alpha: 0.16 + 0.2 * Film.chance(step, 60 + lane))
            out = CIImage(color: pale).cropped(to: line).composited(over: out)
        }
        for layer in 0..<2 where Film.chance(step, 70 + layer) < 0.18 + 0.75 * wear {
            let all = Self.dust
            let bits = all[Int(Film.chance(step, 80 + layer) * CGFloat(all.count)) % all.count]
            let flip: CGFloat = Film.chance(step, 90 + layer) < 0.5 ? -1 : 1
            let size = max(e.width, e.height) / bits.extent.width
            out = bits.transformed(by: CGAffineTransform(translationX: e.midX, y: e.midY).scaledBy(x: size * flip, y: size)
                .translatedBy(x: -bits.extent.midX, y: -bits.extent.midY)).cropped(to: e).composited(over: out)
        }
        return out.cropped(to: e)
    }

    /// Specks and hairs, drawn once.
    private static let dust: [CIImage] = (0..<8).compactMap { (sheet: Int) -> CIImage? in
        let side: CGFloat = 1000
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let drawn = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { c in
            func r(_ i: Int) -> CGFloat { Film.chance(sheet, 100 + i) }
            for i in 0..<9 {
                let n = i * 10
                let light = r(n) < 0.3
                UIColor(white: light ? 1 : 0.05, alpha: 0.45 + 0.4 * r(n + 1)).setFill()
                let w = 1.5 + pow(r(n + 2), 3) * 9
                c.cgContext.fillEllipse(in: CGRect(x: r(n + 3) * side, y: r(n + 4) * side, width: w, height: w * (0.5 + r(n + 5))))
            }
            guard sheet % 3 == 0 else { return }
            let from = CGPoint(x: r(200) * side, y: r(201) * side)
            func near(_ i: Int) -> CGPoint { CGPoint(x: from.x + (r(i) - 0.5) * 130, y: from.y + (r(i + 1) - 0.5) * 130) }
            let hair = UIBezierPath()
            hair.move(to: from)
            hair.addCurve(to: near(202), controlPoint1: near(204), controlPoint2: near(206))
            hair.lineWidth = 1.6
            UIColor(white: 0.05, alpha: 0.7).setStroke()
            hair.stroke()
        }
        return drawn.cgImage.map { CIImage(cgImage: $0) }
    }

    /// The camera's film gate: a dark edge with round corners.
    private static func gate(_ image: CIImage, unit: CGFloat) -> CIImage {
        let e = image.extent
        let hole = CIFilter.roundedRectangleGenerator()
        hole.extent = e.insetBy(dx: 16 * unit, dy: 16 * unit)
        hole.radius = Float(54 * unit)
        hole.color = .white
        let black = CIImage(color: CIColor(red: 0.012, green: 0.008, blue: 0.006)).cropped(to: e)
        guard let shape = hole.outputImage else { return image }
        let f = CIFilter.blendWithMask()
        f.inputImage = image
        f.backgroundImage = black
        f.maskImage = Film.blur(shape.composited(over: CIImage(color: .black)).cropped(to: e), 2.5 * unit)
        return f.outputImage?.cropped(to: e) ?? image
    }
}

/// An early digital camcorder: hard edges, burnt-out whites, and blocks when the tape slips.
enum MiniDV {
    static func play(_ picture: CIImage, _ tape: Tape, time: Double) -> CIImage {
        let area = picture.extent
        let unit = min(area.width, area.height) / 1080
        let wear = CGFloat(min(max(tape.wear, 0), 1))

        // 480 lines, then sharpened by the camera until edges get a pale outline.
        let sharp = CIFilter.unsharpMask()
        sharp.inputImage = Film.blur(picture, 1.5 * unit).clampedToExtent()
        sharp.radius = Float(3.4 * unit)
        sharp.intensity = 1.5
        let crisp = Film.clamp(sharp.outputImage?.cropped(to: area) ?? picture)
        let mix = CIFilter.luminosityBlendMode()
        mix.inputImage = crisp
        mix.backgroundImage = VHS.smear(picture, 9 * unit)
        var image = mix.outputImage?.cropped(to: area) ?? crisp

        // A small sensor runs out of room early, so whites burn out with a cool cast.
        image = Film.tone(image, saturation: 1.1, contrast: 1.12, brightness: 0.01)
        image = Film.clamp(Film.tint(image, (1.17, 1.2, 1.27)))
        image = streaks(image, from: picture)
        image = VHS.snow(image, size: CGSize(width: 2.25 * unit, height: 2.25 * unit), amount: 0.09)
        return blocks(image, unit: unit, wear: wear, time: time).cropped(to: area)
    }

    /// Strong lights spill up and down the whole sensor.
    private static func streaks(_ image: CIImage, from picture: CIImage) -> CIImage {
        let e = picture.extent
        let shrink = 180 / min(e.width, e.height)
        let small = picture.transformed(by: CGAffineTransform(scaleX: shrink, y: shrink), highQualityDownsample: true)
        let f = CIFilter.motionBlur()
        // Dark beyond the edges, so a bright sky doesn't flood the picture.
        f.inputImage = Film.highlights(small, above: 0.93)
        f.radius = 90
        f.angle = .pi / 2
        guard let light = f.outputImage else { return image }
        let back = Film.tint(Film.blur(light, 1.5), (0.24, 0.22, 0.28)).transformed(by: CGAffineTransform(scaleX: 1 / shrink, y: 1 / shrink))
        return Film.screen(back.composited(over: CIImage(color: .black)), over: image)
    }

    /// Squares of picture that arrive late, in the wrong place, or not at all.
    private static func blocks(_ image: CIImage, unit: CGFloat, wear: CGFloat, time: Double) -> CIImage {
        guard wear > 0 else { return image }
        let cycle = 7 - 5 * Double(wear)
        let turn = Int(time / cycle)
        guard time.truncatingRemainder(dividingBy: cycle) < 0.3 + 0.4 * Double(wear) else { return image }
        let e = image.extent
        let step = Int(time * 12)
        let side = 36 * unit
        let coarse = CIFilter.pixellate()
        coarse.inputImage = image.clampedToExtent()
        coarse.center = CGPoint(x: e.minX, y: e.minY)
        coarse.scale = Float(side)
        let mosaic = coarse.outputImage ?? image
        // Trouble gathers in a few rows, as it does when a head skips a track.
        let rows = Int(e.height / side), columns = Int(e.width / side)
        var out = image
        for i in 0..<Int(4 + 12 * wear) {
            let band = Int(Film.chance(turn, 10 + i % 3) * CGFloat(rows))
            let row = min(band + Int(Film.chance(step, 20 + i) * 3), max(rows - 1, 0))
            let column = Int(Film.chance(step, 40 + i) * CGFloat(columns))
            let long = 1 + Int(Film.chance(step, 60 + i) * 7)
            let spot = CGRect(x: e.minX + CGFloat(column) * side, y: e.minY + CGFloat(row) * side, width: CGFloat(long) * side, height: side)
            let dx: CGFloat = (Film.chance(step, 80 + i) - 0.5) * 10 * side
            let dy: CGFloat = (Film.chance(step, 90 + i) - 0.5) * 4 * side
            let shift = CGAffineTransform(translationX: dx, y: dy)
            let patch = Film.chance(step, 70 + i) < 0.55 ? mosaic : image.clampedToExtent().transformed(by: shift)
            out = patch.cropped(to: spot.intersection(e)).composited(over: out)
        }
        return out
    }
}

/// A studio camera with glass tubes: soft, glowing, and slow to forget a bright light.
enum Tube {
    /// `glow` is the small picture of lights and their trails.
    static func play(_ picture: CIImage, _ tape: Tape, glow: CIImage?) -> CIImage {
        let area = picture.extent
        let unit = min(area.width, area.height) / 1080
        let wear = CGFloat(min(max(tape.wear, 0), 1))

        let mix = CIFilter.luminosityBlendMode()
        mix.inputImage = Film.blur(picture, 2.4 * unit)
        mix.backgroundImage = VHS.smear(picture, 20 * unit)
        var image = mix.outputImage?.cropped(to: area) ?? picture
        image = fringed(image, by: 2.6 * unit)
        image = Film.tone(image, saturation: 1.18, contrast: 0.97, brightness: 0)
        image = Film.tint(image, (1.03, 1, 0.92), lift: (0.002, 0.003, 0.005))

        if let glow, glow.extent.width > 0, glow.extent.height > 0 {
            let size = CGAffineTransform(translationX: area.minX, y: area.minY)
                .scaledBy(x: area.width / glow.extent.width, y: area.height / glow.extent.height)
            // A tight trail, and a wide halo around it.
            let trail = Film.blur(glow, 1).transformed(by: size)
            let halo = Film.tint(Film.blur(glow, 9), (0.5, 0.42, 0.36)).transformed(by: size)
            image = Film.screen(halo, over: image)
            image = Film.screen(Film.tint(trail, (0.8 + 0.2 * wear, 0.72, 0.6)), over: image)
        }
        image = VHS.scanLines(image, unit: unit, depth: 0.12)
        image = VHS.snow(image, size: CGSize(width: 4 * unit, height: 2.25 * unit), amount: 0.09)
        return Film.vignette(image, 0.3)
    }

    /// Each colour had its own tube, and they never lined up perfectly.
    private static func fringed(_ image: CIImage, by gap: CGFloat) -> CIImage {
        func only(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ dx: CGFloat) -> CIImage {
            Film.tint(image, (r, g, b)).clampedToExtent().transformed(by: CGAffineTransform(translationX: dx, y: 0)).cropped(to: image.extent)
        }
        func add(_ a: CIImage, _ b: CIImage) -> CIImage {
            // The brighter of each colour, which here is the only one, so transparency stays untouched.
            let f = CIFilter.maximumCompositing()
            f.inputImage = a
            f.backgroundImage = b
            return f.outputImage ?? a
        }
        return add(add(only(1, 0, 0, gap), only(0, 1, 0, 0)), only(0, 0, 1, -gap)).cropped(to: image.extent)
    }
}

/// Makes sound match the picture. Keeps its place between buffers.
struct OldSound {
    private var low: Float = 0
    private var base: Float = 0
    private var count = 0

    mutating func play(_ samples: UnsafeMutableBufferPointer<Int16>, rate: Double, as reel: Reel) {
        guard rate > 0 else { return }
        switch reel {
        case .clean, .miniDV:
            return
        case .vhs:
            // Dull treble and a little hiss, like a cassette's mono track.
            for i in samples.indices {
                low += 0.45 * (Float(samples[i]) - low)
                samples[i] = Self.fit(low + .random(in: -70...70))
            }
        case .super8:
            // A thin voice behind the projector, which clacks once for each picture.
            let beat = max(Int(rate / 18), 1)
            for i in samples.indices {
                let voice = thin(Float(samples[i]), treble: 0.35, bass: 0.03)
                let t = Float(count % beat) / Float(rate)
                let late = Float((count + beat / 2) % beat) / Float(rate)
                let hit: Float = 900 * exp(-t * 260) + 380 * exp(-late * 320)
                let clack: Float = Float.random(in: -1...1) * hit
                let motor: Float = 90 * sin(turn(110, rate))
                samples[i] = Self.fit(voice * 0.9 + clack + motor + .random(in: -60...60))
                count = (count + 1) % (beat * Int(rate))
            }
        case .tube:
            // A small television speaker with a trace of mains hum.
            for i in samples.indices {
                let voice = thin(Float(samples[i]), treble: 0.4, bass: 0.05)
                let hum: Float = 45 * sin(turn(60, rate))
                samples[i] = Self.fit(voice * 1.15 + hum + .random(in: -30...30))
                count = (count + 1) % Int(rate)
            }
        }
    }

    /// How far round a tone is, in radians.
    private func turn(_ tone: Float, _ rate: Double) -> Float {
        2 * Float.pi * tone * Float(count % Int(rate)) / Float(rate)
    }

    private mutating func thin(_ sample: Float, treble: Float, bass: Float) -> Float {
        low += treble * (sample - low)
        base += bass * (low - base)
        return low - base
    }

    private static func fit(_ value: Float) -> Int16 { Int16(max(-32_000, min(32_000, value))) }
}
