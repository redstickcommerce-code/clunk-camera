import Foundation
import simd

typealias RGB = SIMD3<Float>

/// A film look. Add or edit entries in `Look.all` to make your own.
struct Look: Identifiable {
    let id: String
    let name: String
    let swatch: (UInt32, UInt32)
    var contrast: Float = 0
    var saturation: Float = 1
    var warmth: Float = 0
    var fade: Float = 0
    var shadows = RGB(0, 0, 0)
    var highlights = RGB(0, 0, 0)
    var vignette: Float = 0
    /// Channel mix for black and white looks.
    var mono: RGB?

    static let lutPrefix = "lut:"

    /// A built-in look, or a stand-in for an imported LUT.
    static func find(_ id: String) -> Look {
        if let look = all.first(where: { $0.id == id }) { return look }
        guard id.hasPrefix(lutPrefix) else { return all[0] }
        let file = String(id.dropFirst(lutPrefix.count))
        return Look(id: id, name: (file as NSString).deletingPathExtension, swatch: (0xD8446F, 0x2DE0C8))
    }

    static let all: [Look] = [
        Look(id: "plain", name: "Plain", swatch: (0x7AA7D9, 0xE9C39A)),
        Look(id: "porch", name: "Porch", swatch: (0xE8A25A, 0x8A3F2B), contrast: 0.12, saturation: 1.08, warmth: 0.35,
             fade: 0.05, shadows: RGB(0.03, 0, -0.03), highlights: RGB(0.04, 0.02, -0.05), vignette: 0.25),
        Look(id: "bayou", name: "Bayou", swatch: (0x33594F, 0xC7B46A), contrast: 0.18, saturation: 0.82, warmth: 0.08,
             fade: 0.07, shadows: RGB(-0.03, 0.03, 0.01), highlights: RGB(0.04, 0.03, -0.05), vignette: 0.35),
        Look(id: "diner", name: "Diner", swatch: (0xE5304A, 0x38C6C0), contrast: 0.35, saturation: 1.35, warmth: 0.05,
             shadows: RGB(-0.02, 0.01, 0.04), highlights: RGB(0.03, 0, -0.02), vignette: 0.15),
        Look(id: "den", name: "Den", swatch: (0xD9C7A5, 0x6F8A86), contrast: -0.1, saturation: 0.78, warmth: 0.18,
             fade: 0.14, shadows: RGB(0, 0.02, 0.04), highlights: RGB(0.03, 0.02, -0.04), vignette: 0.3),
        Look(id: "drivein", name: "Drive-in", swatch: (0x0F6B7A, 0xF08A4B), contrast: 0.28, saturation: 1.05, warmth: -0.05,
             shadows: RGB(-0.05, 0.02, 0.06), highlights: RGB(0.08, 0.01, -0.08), vignette: 0.4),
        Look(id: "frost", name: "Cold snap", swatch: (0xCFE4F5, 0x4A6FA5), contrast: 0.05, saturation: 0.7, warmth: -0.35,
             fade: 0.06, shadows: RGB(-0.02, 0, 0.05), vignette: 0.1),
        Look(id: "news", name: "Newsprint", swatch: (0xF2F2F2, 0x222222), contrast: 0.35, vignette: 0.3,
             mono: RGB(0.35, 0.5, 0.15)),
        Look(id: "redfilter", name: "Red filter", swatch: (0xBBBBBB, 0x000000), contrast: 0.6, vignette: 0.45,
             mono: RGB(0.85, 0.25, -0.1))
    ]
}

/// A 3D .cube LUT.
struct LUT {
    let size: Int
    let values: [RGB]

    init?(text: String) {
        var n = 0
        var out: [RGB] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts[0] == "LUT_3D_SIZE", parts.count > 1 {
                n = Int(parts[1]) ?? 0
                guard (2...64).contains(n) else { return nil }
                out.reserveCapacity(n * n * n)
            } else if parts[0] == "DOMAIN_MIN" {
                guard parts.dropFirst().allSatisfy({ Float($0) == 0 }) else { return nil }
            } else if parts[0] == "DOMAIN_MAX" {
                guard parts.dropFirst().allSatisfy({ Float($0) == 1 }) else { return nil }
            } else if parts.count == 3, let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) {
                out.append(RGB(r, g, b))
            }
        }
        guard n > 0, out.count == n * n * n else { return nil }
        size = n
        values = out
    }

    func sample(_ c: RGB) -> RGB {
        let p = simd_clamp(c, RGB(repeating: 0), RGB(repeating: 1)) * Float(size - 1)
        let r0 = Int(p.x), g0 = Int(p.y), b0 = Int(p.z)
        let r1 = min(r0 + 1, size - 1), g1 = min(g0 + 1, size - 1), b1 = min(b0 + 1, size - 1)
        let fr = p.x - Float(r0), fg = p.y - Float(g0), fb = p.z - Float(b0)
        func at(_ r: Int, _ g: Int, _ b: Int) -> RGB { values[r + size * (g + size * b)] }
        let near0 = simd_mix(at(r0, g0, b0), at(r1, g0, b0), RGB(repeating: fr))
        let near1 = simd_mix(at(r0, g1, b0), at(r1, g1, b0), RGB(repeating: fr))
        let far0 = simd_mix(at(r0, g0, b1), at(r1, g0, b1), RGB(repeating: fr))
        let far1 = simd_mix(at(r0, g1, b1), at(r1, g1, b1), RGB(repeating: fr))
        let near = simd_mix(near0, near1, RGB(repeating: fg))
        let far = simd_mix(far0, far1, RGB(repeating: fg))
        return simd_mix(near, far, RGB(repeating: fb))
    }
}

/// The .cube files you have loaded, kept in the app's Documents folder. Safe to use from any thread.
final class LUTLibrary {
    static let shared = LUTLibrary()
    private let lock = NSLock()
    private var cache: [String: LUT] = [:]
    private let folder: URL

    private init() {
        folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("LUTs")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Version 1 kept a single LUT in one slot.
        let old = folder.deletingLastPathComponent().appendingPathComponent("my.cube")
        if FileManager.default.fileExists(atPath: old.path) {
            try? FileManager.default.moveItem(at: old, to: folder.appendingPathComponent("My LUT.cube"))
        }
    }

    var ids: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return files.filter { $0.lowercased().hasSuffix(".cube") }.sorted().map { Look.lutPrefix + $0 }
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent(String(id.dropFirst(Look.lutPrefix.count))) }

    func lut(for id: String) -> LUT? {
        guard id.hasPrefix(Look.lutPrefix) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let saved = cache[id] { return saved }
        guard let text = try? String(contentsOf: file(id), encoding: .utf8), let lut = LUT(text: text) else { return nil }
        cache[id] = lut
        return lut
    }

    /// Copies a file in and returns its look ID, or nil if it isn't a usable 3D LUT.
    func add(_ url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8), let lut = LUT(text: text) else { return nil }
        let id = Look.lutPrefix + url.deletingPathExtension().lastPathComponent + ".cube"
        guard (try? text.write(to: file(id), atomically: true, encoding: .utf8)) != nil else { return nil }
        lock.lock()
        cache[id] = lut
        lock.unlock()
        return id
    }

    func remove(_ id: String) {
        try? FileManager.default.removeItem(at: file(id))
        lock.lock()
        cache[id] = nil
        lock.unlock()
    }
}

enum Cube {
    static let size = 33
    private static let luma = RGB(0.2126, 0.7152, 0.0722)
    private static let zero = RGB(repeating: 0)
    private static let one = RGB(repeating: 1)

    /// Bakes a look, warmth and strength into colour cube data for Core Image.
    static func bake(look: Look, lut: LUT?, warmth: Float, tint: Float, strength: Float) -> Data {
        let top = Float(size - 1)
        let userGain = gain(warmth) * RGB(1 + 0.06 * tint, 1 - 0.1 * tint, 1 + 0.06 * tint)
        let lookGain = gain(look.warmth)
        var out: [Float] = []
        out.reserveCapacity(size * size * size * 4)
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let base = simd_clamp(RGB(Float(r), Float(g), Float(b)) / top * userGain, zero, one)
                    let graded: RGB
                    if let lut {
                        graded = lut.sample(base)
                    } else {
                        graded = grade(base * lookGain, look)
                    }
                    let c = simd_clamp(simd_mix(base, graded, RGB(repeating: strength)), zero, one)
                    out.append(c.x)
                    out.append(c.y)
                    out.append(c.z)
                    out.append(1)
                }
            }
        }
        return out.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private static func gain(_ w: Float) -> RGB {
        RGB(powf(1 + 0.28 * w, 1 / 2.2), 1, powf(1 - 0.28 * w, 1 / 2.2))
    }

    private static func grade(_ input: RGB, _ k: Look) -> RGB {
        var c = simd_clamp(input, zero, one)
        if let mono = k.mono {
            c = RGB(repeating: simd_dot(c, mono))
        } else {
            c = simd_mix(RGB(repeating: simd_dot(c, luma)), c, RGB(repeating: k.saturation))
        }
        c = simd_clamp(c, zero, one)
        if k.contrast >= 0 {
            let curve = c * c * (RGB(repeating: 3) - 2 * c)
            c = simd_mix(c, curve, RGB(repeating: min(k.contrast * 1.4, 1)))
        } else {
            c = simd_mix(c, RGB(repeating: 0.5), RGB(repeating: -k.contrast))
        }
        let l = min(max(simd_dot(c, luma), 0), 1)
        let dark: Float = (1 - l) * (1 - l) * 1.6
        let light: Float = l * l * 1.4
        c += k.shadows * dark
        c += k.highlights * light
        return c * (1 - k.fade) + RGB(0.62, 0.60, 0.64) * k.fade
    }
}
