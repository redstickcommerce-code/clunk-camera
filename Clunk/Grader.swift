import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit

/// Every choice that shapes a finished picture. Saved beside each shot so it can be changed later.
struct Edit: Codable, Equatable {
    var look = "plain"
    var warmth: Float = 0
    var tint: Float = 0
    var strength: Float = 1
    var grain: Float = 0
    /// 0 off, 1 low, 2 medium, 3 high.
    var range = 0
    var exposure: Float = 0
    /// Short side over long side. 0 keeps the original shape.
    var ratio: CGFloat = 0.75
    var zoom: CGFloat = 1
    /// Where the crop sits in the spare picture, -1...1 from the left and from the top.
    var panX: CGFloat = 0
    var panY: CGFloat = 0
    var turns = 0
    var flip = false
    var straighten = 0.0
    var stamp = false
}

/// An edit with its colour cube baked, ready to draw.
struct Recipe {
    var edit: Edit
    let cube: Data
    let vignette: Float

    init(_ edit: Edit) {
        let look = Look.find(edit.look)
        self.edit = edit
        cube = Cube.bake(look: look, lut: LUTLibrary.shared.lut(for: edit.look), warmth: edit.warmth,
                         tint: edit.tint, strength: edit.strength)
        vignette = look.vignette * edit.strength
    }
}

/// Drawing aids that appear in the viewfinder and never in the photo.
struct Aids {
    var zebra = false
    var peaking = false
    /// 0 off, 1 colour, 2 mono.
    var histogram = 0
}

enum Grader {
    static let context = CIContext(options: [.cacheIntermediates: false])
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let p3 = CGColorSpace(name: CGColorSpace.displayP3)!

    // MARK: Holding the phone

    /// Stands a frame from the upright-only screen the right way up for how the phone is held.
    static func stand(_ image: CIImage, _ hold: Hold) -> CIImage {
        switch hold {
        case .upright: return image
        case .left: return toOrigin(image.oriented(.left))
        case .right: return toOrigin(image.oriented(.right))
        }
    }

    /// Undoes `stand`, ready for the screen.
    static func lay(_ image: CIImage, _ hold: Hold) -> CIImage {
        switch hold {
        case .upright: return image
        case .left: return toOrigin(image.oriented(.right))
        case .right: return toOrigin(image.oriented(.left))
        }
    }

    // MARK: Shape

    private static func toOrigin(_ image: CIImage) -> CIImage {
        image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    static func shape(_ source: CIImage, _ edit: Edit, punch: CGFloat = 1) -> CIImage {
        var image = source
        if edit.flip { image = toOrigin(image.transformed(by: CGAffineTransform(scaleX: -1, y: 1))) }
        let turns = ((edit.turns % 4) + 4) % 4
        if turns > 0 {
            image = toOrigin(image.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(turns) * .pi / 2)))
        }
        if abs(edit.straighten) > 0.01 {
            let e = image.extent
            let angle = CGFloat(edit.straighten) * .pi / 180
            // Shrink the frame until no empty corner shows.
            let cover = cos(abs(angle)) + sin(abs(angle)) * max(e.width / e.height, e.height / e.width)
            let spin = CGAffineTransform(translationX: e.midX, y: e.midY).rotated(by: -angle).translatedBy(x: -e.midX, y: -e.midY)
            let w = e.width / cover
            let h = e.height / cover
            image = toOrigin(image.transformed(by: spin)
                .cropped(to: CGRect(x: e.midX - w / 2, y: e.midY - h / 2, width: w, height: h)))
        }
        return crop(image, edit, punch: punch)
    }

    private static func crop(_ image: CIImage, _ edit: Edit, punch: CGFloat) -> CIImage {
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return image }
        var w = e.width
        var h = e.height
        if edit.ratio > 0 {
            let r = e.width > e.height ? 1 / edit.ratio : edit.ratio
            if w / h > r { w = h * r } else { h = w / r }
        }
        let zoom = max(edit.zoom, 1) * punch
        w = max((w / zoom).rounded(.down), 1)
        h = max((h / zoom).rounded(.down), 1)
        let x = e.midX - w / 2 + min(max(edit.panX, -1), 1) * (e.width - w) / 2
        let y = e.midY - h / 2 - min(max(edit.panY, -1), 1) * (e.height - h) / 2
        return toOrigin(image.cropped(to: CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h)))
    }

    // MARK: Colour

    /// Colours an image that already has its final shape.
    static func grade(_ shaped: CIImage, _ recipe: Recipe) -> CIImage {
        let edit = recipe.edit
        let extent = shaped.extent
        let short = min(extent.width, extent.height)
        var image = shaped

        if edit.exposure != 0 {
            let f = CIFilter.exposureAdjust()
            f.inputImage = image
            f.ev = edit.exposure
            image = f.outputImage ?? image
        }
        if edit.range > 0 {
            let f = CIFilter.highlightShadowAdjust()
            f.inputImage = image
            f.highlightAmount = 1 - 0.25 * Float(edit.range)
            f.shadowAmount = 0.25 * Float(edit.range)
            image = f.outputImage ?? image
        }

        let cube = CIFilter.colorCubeWithColorSpace()
        cube.inputImage = image
        cube.cubeDimension = Float(Cube.size)
        cube.cubeData = recipe.cube
        cube.colorSpace = sRGB
        image = cube.outputImage ?? image

        if recipe.vignette > 0.01 {
            let v = CIFilter.vignetteEffect()
            v.inputImage = image
            v.center = CGPoint(x: extent.midX, y: extent.midY)
            v.radius = Float(hypot(extent.width, extent.height) / 2)
            v.intensity = recipe.vignette
            v.falloff = 0.5
            image = v.outputImage ?? image
        }

        if edit.grain > 0, let noise = CIFilter.randomGenerator().outputImage {
            let size = max(short / 900, 0.6)
            let shift = CGAffineTransform(translationX: -.random(in: 0...400), y: -.random(in: 0...400))
            let amount = CGFloat(edit.grain) * 0.05
            let grey = CIFilter.colorMatrix()
            grey.inputImage = noise.transformed(by: shift.scaledBy(x: size, y: size))
            grey.rVector = CIVector(x: amount, y: 0, z: 0, w: 0)
            grey.gVector = CIVector(x: amount, y: 0, z: 0, w: 0)
            grey.bVector = CIVector(x: amount, y: 0, z: 0, w: 0)
            grey.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            let mid = 0.5 - amount / 2
            grey.biasVector = CIVector(x: mid, y: mid, z: mid, w: 1)
            let blend = CIFilter.overlayBlendMode()
            blend.inputImage = grey.outputImage
            blend.backgroundImage = image
            image = blend.outputImage ?? image
        }
        return image.cropped(to: extent)
    }

    // MARK: Viewfinder

    /// Returns the clean picture, for the histogram, and the one with aids drawn on it.
    static func preview(_ source: CIImage, _ recipe: Recipe, punch: CGFloat, aids: Aids) -> (clean: CIImage, shown: CIImage) {
        let base = shape(source, recipe.edit, punch: punch)
        let clean = grade(base, recipe)
        return (clean, draw(aids, on: clean, base: base))
    }

    /// `base` is the ungraded picture, with the same shape as `image`.
    static func draw(_ aids: Aids, on image: CIImage, base: CIImage) -> CIImage {
        guard aids.zebra || aids.peaking else { return image }
        var shown = image
        if aids.zebra {
            // Judged on the ungraded picture, so a faded look can't hide lost detail.
            let light = luma(base)
            shown = paint(stripes(CIColor(red: 1, green: 0.2, blue: 0.2)), where: threshold(light, 0.9), over: shown)
            let inverse = CIFilter.colorInvert()
            inverse.inputImage = light
            if let dark = inverse.outputImage {
                shown = paint(stripes(CIColor(red: 0.2, green: 0.45, blue: 1)), where: threshold(dark, 0.996), over: shown)
            }
        }
        if aids.peaking {
            let edges = CIFilter.edges()
            edges.inputImage = luma(base).clampedToExtent()
            edges.intensity = 6
            if let lines = edges.outputImage?.cropped(to: base.extent) {
                shown = paint(CIImage(color: CIColor(red: 0.3, green: 1, blue: 0.4)), where: threshold(lines, 0.35), over: shown)
            }
        }
        return shown.cropped(to: image.extent)
    }

    private static func luma(_ image: CIImage) -> CIImage {
        let f = CIFilter.colorMatrix()
        let weights = CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)
        f.inputImage = image
        f.rVector = weights
        f.gVector = weights
        f.bVector = weights
        return f.outputImage ?? image
    }

    private static func threshold(_ image: CIImage, _ level: Float) -> CIImage? {
        let f = CIFilter.colorThreshold()
        f.inputImage = image
        f.threshold = level
        return f.outputImage
    }

    private static func stripes(_ color: CIColor) -> CIImage {
        let f = CIFilter.stripesGenerator()
        f.color0 = color
        f.color1 = CIColor(red: 0, green: 0, blue: 0)
        f.width = 8
        f.sharpness = 1
        return (f.outputImage ?? CIImage(color: color)).transformed(by: CGAffineTransform(rotationAngle: .pi / 4))
    }

    private static func paint(_ top: CIImage, where mask: CIImage?, over image: CIImage) -> CIImage {
        let f = CIFilter.blendWithMask()
        f.inputImage = top.cropped(to: image.extent)
        f.backgroundImage = image
        f.maskImage = mask
        return f.outputImage ?? image
    }

    static let bins = 64

    /// Brightness counts from dark to light, one list per channel (one list only for mono), scaled to 0...1.
    static func histogram(_ image: CIImage, mono: Bool) -> [[Float]] {
        let curve = CIFilter.linearToSRGBToneCurve()
        curve.inputImage = mono ? luma(image) : image
        let f = CIFilter.areaHistogram()
        f.inputImage = curve.outputImage
        f.extent = image.extent
        f.scale = 1
        f.count = bins
        guard let output = f.outputImage else { return [] }
        var pixels = [Float](repeating: 0, count: bins * 4)
        context.render(output, toBitmap: &pixels, rowBytes: bins * 16,
                       bounds: CGRect(x: 0, y: 0, width: bins, height: 1), format: .RGBAf, colorSpace: nil)
        let lists: [[Float]] = (0..<(mono ? 1 : 3)).map { channel in (0..<bins).map { pixels[$0 * 4 + channel] } }
        // One blown-out or black bin shouldn't flatten everything else.
        let peak = max(lists.flatMap { $0.dropFirst().dropLast() }.max() ?? 0, 0.0001)
        return lists.map { $0.map { min($0 / peak, 1) } }
    }

    // MARK: Finished photos

    /// Opens a captured or imported picture, upright. `natural` develops the RAW with very little smoothing or sharpening.
    static func open(photo: Data, dng: Data?, natural: Bool) -> CIImage? {
        if natural, let dng, let raw = CIRAWFilter(imageData: dng, identifierHint: "com.adobe.raw-image") {
            if raw.isLuminanceNoiseReductionSupported { raw.luminanceNoiseReductionAmount = 0.1 }
            if raw.isColorNoiseReductionSupported { raw.colorNoiseReductionAmount = 0.5 }
            if raw.isSharpnessSupported { raw.sharpnessAmount = 0.2 }
            if raw.isLocalToneMapSupported { raw.localToneMapAmount = 0 }
            if let image = raw.outputImage, !image.extent.isInfinite, !image.extent.isEmpty { return toOrigin(image) }
        }
        return CIImage(data: photo, options: [.applyOrientationProperty: true]).map(toOrigin)
    }

    /// Returns a finished JPEG or HEIC that keeps the camera metadata of `photo`.
    static func develop(photo: Data, dng: Data?, natural: Bool, recipe: Recipe, heic: Bool, date: Date) -> Data? {
        guard let source = open(photo: photo, dng: dng, natural: natural) else { return nil }
        var properties = CIImage(data: photo)?.properties ?? [:]
        var image = grade(shape(source, recipe.edit), recipe)
        if recipe.edit.stamp { image = stamped(image, date: date) }

        // Apple's private notes describe the untouched original, so they don't belong on a finished picture.
        properties[kCGImagePropertyMakerAppleDictionary as String] = nil
        // The pixels are upright now, so the old rotation tags must go.
        properties[kCGImagePropertyOrientation as String] = 1
        let tiffKey = kCGImagePropertyTIFFDictionary as String
        if var tiff = properties[tiffKey] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            properties[tiffKey] = tiff
        }
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        let tagged = image.settingProperties(properties)
        if heic, let data = context.heifRepresentation(of: tagged, format: .RGBA8, colorSpace: p3, options: [quality: 0.9]) {
            return data
        }
        return context.jpegRepresentation(of: tagged, colorSpace: p3, options: [quality: 0.94])
    }

    private static func stamped(_ image: CIImage, date: Date) -> CIImage {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM dd ''yy"
        let short = min(image.extent.width, image.extent.height)
        let size = short * 0.042
        let text = NSAttributedString(string: formatter.string(from: date), attributes: [
            .font: UIFont.monospacedSystemFont(ofSize: size, weight: .semibold),
            .foregroundColor: UIColor(red: 1, green: 0.54, blue: 0.24, alpha: 1)
        ])
        let box = text.size()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let picture = UIGraphicsImageRenderer(size: box, format: format).image { _ in text.draw(at: .zero) }
        guard let cg = picture.cgImage else { return image }
        let x = image.extent.maxX - box.width - size * 1.2
        return CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(translationX: x, y: size * 1.1))
            .composited(over: image)
            .cropped(to: image.extent)
    }
}
