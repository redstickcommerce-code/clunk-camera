import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// How an old movie should look.
struct Tape: Equatable {
    var reel = Reel.vhs
    /// 0 is fresh, 1 has been played a thousand times.
    var wear: Float = 0.5
    /// The camcorder's date and time in the corner.
    var date = true
}

/// Makes a picture look like it was played back from a VHS cassette.
enum VHS {
    /// `time` is in seconds and drives everything that moves.
    static func play(_ picture: CIImage, _ tape: Tape, time: Double) -> CIImage {
        let area = picture.extent
        let unit = min(area.width, area.height) / 1080
        let wear = CGFloat(min(max(tape.wear, 0), 1))
        var image = colourBleed(picture, unit: unit, wear: wear)

        // Tape sits a little washed out and warm, and never quite reaches black.
        let tone = CIFilter.colorControls()
        tone.inputImage = image
        tone.saturation = 1.2
        tone.contrast = 0.9
        tone.brightness = 0.02
        image = tone.outputImage ?? image

        image = tracking(image, unit: unit, wear: wear, time: time)
        image = scanLines(image, unit: unit, depth: 0.26)
        image = snow(image, size: CGSize(width: 5 * unit, height: 2 * unit), amount: 0.07 + 0.13 * wear)
        return image.cropped(to: area)
    }

    static func smear(_ image: CIImage, _ radius: CGFloat) -> CIImage {
        let f = CIFilter.motionBlur()
        f.inputImage = image.clampedToExtent()
        f.radius = Float(radius)
        f.angle = 0
        return f.outputImage?.cropped(to: image.extent) ?? image
    }

    /// VHS stores colour far more coarsely than brightness, and slightly late, so colours run off to the right.
    private static func colourBleed(_ image: CIImage, unit: CGFloat, wear: CGFloat) -> CIImage {
        let sharp = CIFilter.unsharpMask()
        sharp.inputImage = smear(image, 2.5 * unit).clampedToExtent()
        sharp.radius = Float(5 * unit)
        sharp.intensity = 0.8
        let late = CGAffineTransform(translationX: (7 + 7 * wear) * unit, y: 0)
        let colour = smear(image, (16 + 14 * wear) * unit).clampedToExtent().transformed(by: late)
        let mix = CIFilter.luminosityBlendMode()
        mix.inputImage = sharp.outputImage?.cropped(to: image.extent) ?? image
        mix.backgroundImage = colour.cropped(to: image.extent)
        return mix.outputImage?.cropped(to: image.extent) ?? image
    }

    /// The torn strip along the bottom, and a band of trouble that climbs the picture now and then.
    private static func tracking(_ image: CIImage, unit: CGFloat, wear: CGFloat, time: Double) -> CIImage {
        let area = image.extent
        var out = image
        func shove(_ strip: CGRect, by dx: CGFloat) {
            out = image.clampedToExtent().transformed(by: CGAffineTransform(translationX: dx, y: 0))
                .cropped(to: strip.intersection(area)).composited(over: out)
        }

        let foot = 12 * unit
        for i in 0..<3 {
            let sway = CGFloat(sin(time * 23 + Double(i) * 1.9)) * 10 + CGFloat(3 - i) * 14
            shove(CGRect(x: area.minX, y: area.minY + CGFloat(i) * foot / 3, width: area.width, height: foot / 3), by: sway * unit * (0.5 + wear))
        }
        out = flecks(out, in: CGRect(x: area.minX, y: area.minY, width: area.width, height: foot), unit: unit, level: 0.72)

        guard wear > 0 else { return out }
        let cycle = 9 - 5 * Double(wear)
        let phase = time.truncatingRemainder(dividingBy: cycle) / 1.6
        if phase < 1 {
            let height = (50 + 60 * wear) * unit
            let bottom = area.minY + CGFloat(phase) * (area.height + height) - height
            let slices = 6
            for i in 0..<slices {
                // Strongest in the middle of the band.
                let bend = sin(Double(i) + 0.5) * 6 + sin((Double(i) + 0.5) / Double(slices) * .pi) * 34
                let strip = CGRect(x: area.minX, y: bottom + CGFloat(i) * height / CGFloat(slices), width: area.width, height: height / CGFloat(slices))
                shove(strip, by: CGFloat(bend) * unit * (0.4 + wear))
            }
            out = flecks(out, in: CGRect(x: area.minX, y: bottom, width: area.width, height: height).intersection(area),
                         unit: unit, level: Float(0.82 - 0.1 * wear))
        }
        return out
    }

    private static func noise(stretch: CGSize, over area: CGRect) -> CIImage? {
        let shift = CGAffineTransform(translationX: -CGFloat.random(in: 0...500), y: -CGFloat.random(in: 0...500))
        return CIFilter.randomGenerator().outputImage?.transformed(by: shift.scaledBy(x: stretch.width, y: stretch.height))
            .cropped(to: area)
            // The generator's alpha is random too, and would push most values up to white.
            .settingAlphaOne(in: area)
    }

    private static func grey(_ image: CIImage, gain: CGFloat, bias: CGFloat) -> CIImage? {
        let f = CIFilter.colorMatrix()
        f.inputImage = image
        f.rVector = CIVector(x: gain, y: 0, z: 0, w: 0)
        f.gVector = f.rVector
        f.bVector = f.rVector
        f.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        f.biasVector = CIVector(x: bias, y: bias, z: bias, w: 1)
        return f.outputImage
    }

    /// Short white dashes where the tape has lost its coating.
    static func flecks(_ image: CIImage, in strip: CGRect, unit: CGFloat, level: Float) -> CIImage {
        guard !strip.isEmpty, let dots = noise(stretch: CGSize(width: 26 * unit, height: 3 * unit), over: strip).flatMap({ grey($0, gain: 1, bias: 0) })
        else { return image }
        let cut = CIFilter.colorThreshold()
        cut.inputImage = dots.cropped(to: strip)
        cut.threshold = level
        let blend = CIFilter.screenBlendMode()
        blend.inputImage = cut.outputImage?.cropped(to: strip)
        blend.backgroundImage = image
        return blend.outputImage?.cropped(to: image.extent) ?? image
    }

    static func scanLines(_ image: CIImage, unit: CGFloat, depth: CGFloat) -> CIImage {
        let f = CIFilter.stripesGenerator()
        f.color0 = CIColor(red: 1, green: 1, blue: 1)
        f.color1 = CIColor(red: 1 - depth, green: 1 - depth, blue: 1 - depth)
        f.width = Float(max(2.25 * unit, 1))
        f.sharpness = 0.4
        guard let lines = f.outputImage?.transformed(by: CGAffineTransform(rotationAngle: .pi / 2)) else { return image }
        let blend = CIFilter.multiplyCompositing()
        blend.inputImage = lines.cropped(to: image.extent)
        blend.backgroundImage = image
        return blend.outputImage ?? image
    }

    /// Grain made of specks of the given size.
    static func snow(_ image: CIImage, size: CGSize, amount: CGFloat) -> CIImage {
        guard let static_ = noise(stretch: size, over: image.extent).flatMap({ grey($0, gain: amount, bias: 0.5 - amount / 2) })
        else { return image }
        let blend = CIFilter.overlayBlendMode()
        blend.inputImage = static_.cropped(to: image.extent)
        blend.backgroundImage = image
        return blend.outputImage ?? image
    }

    // MARK: Date

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "a h:mm\nMMM. d yyyy"
        return f
    }()
    private static var label: (key: String, image: CIImage)?

    /// Writes the camcorder date in the bottom left. Call from one queue only.
    static func dated(_ image: CIImage, _ date: Date) -> CIImage {
        let size = min(image.extent.width, image.extent.height) * 0.05
        let text = clock.string(from: date).uppercased()
        let key = "\(text)\(size)"
        if label?.key != key {
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.8)
            shadow.shadowOffset = CGSize(width: size * 0.07, height: size * 0.07)
            shadow.shadowBlurRadius = size * 0.04
            let words = NSAttributedString(string: text, attributes: [
                .font: UIFont.monospacedSystemFont(ofSize: size, weight: .bold), .foregroundColor: UIColor(white: 0.96, alpha: 1), .shadow: shadow
            ])
            let box = words.size()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let drawn = UIGraphicsImageRenderer(size: CGSize(width: box.width + size, height: box.height + size * 0.2), format: format)
                .image { _ in words.draw(at: .zero) }
            guard let cg = drawn.cgImage else { return image }
            label = (key, smear(CIImage(cgImage: cg), size * 0.04))
        }
        guard let label else { return image }
        return label.image.transformed(by: CGAffineTransform(translationX: image.extent.minX + size * 1.3, y: image.extent.minY + size * 1.2))
            .composited(over: image).cropped(to: image.extent)
    }
}
