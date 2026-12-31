import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit

/// Everything needed to turn a camera image into a finished picture.
struct Recipe {
    var cube: Data
    var vignette: Float
    var grain: Float
    var ratio: CGFloat
    var zoom: CGFloat
    var stamp: Bool
}

enum Grader {
    static let context = CIContext(options: [.cacheIntermediates: false])
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let p3 = CGColorSpace(name: CGColorSpace.displayP3)!

    static func crop(_ image: CIImage, ratio: CGFloat, zoom: CGFloat) -> CIImage {
        let e = image.extent
        let r = e.width > e.height ? 1 / ratio : ratio
        var w = e.width
        var h = e.height
        if w / h > r { w = h * r } else { h = w / r }
        w = (w / zoom).rounded(.down)
        h = (h / zoom).rounded(.down)
        let rect = CGRect(x: (e.midX - w / 2).rounded(), y: (e.midY - h / 2).rounded(), width: w, height: h)
        return image.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }

    static func apply(_ recipe: Recipe, to source: CIImage, punch: CGFloat = 1) -> CIImage {
        var image = crop(source, ratio: recipe.ratio, zoom: recipe.zoom * punch)
        let extent = image.extent
        let short = min(extent.width, extent.height)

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

        if recipe.grain > 0, let noise = CIFilter.randomGenerator().outputImage {
            let size = max(short / 900, 0.6)
            let shift = CGAffineTransform(translationX: -.random(in: 0...400), y: -.random(in: 0...400))
            let amount = CGFloat(recipe.grain) * 0.05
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

    /// Grades a captured photo and returns a finished JPEG with its camera metadata.
    static func develop(_ data: Data, recipe: Recipe, mirror: Bool) -> Data? {
        guard var source = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        var properties = source.properties
        if mirror {
            source = source.transformed(by: CGAffineTransform(scaleX: -1, y: 1))
        }
        var image = apply(recipe, to: source)
        if recipe.stamp { image = stamped(image) }

        // The pixels are upright now, so the old rotation tags must go.
        properties[kCGImagePropertyOrientation as String] = 1
        let tiffKey = kCGImagePropertyTIFFDictionary as String
        if var tiff = properties[tiffKey] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            properties[tiffKey] = tiff
        }
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        return context.jpegRepresentation(of: image.settingProperties(properties), colorSpace: p3, options: [quality: 0.94])
    }

    private static func stamped(_ image: CIImage) -> CIImage {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM dd ''yy"
        let short = min(image.extent.width, image.extent.height)
        let size = short * 0.042
        let text = NSAttributedString(string: formatter.string(from: Date()), attributes: [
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
