import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }

    var hex: UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(1, v)) * 255) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    /// Moves toward white for positive amounts and toward black for negative ones.
    func shaded(_ amount: Double) -> Color {
        let h = hex
        let end = amount > 0 ? 1.0 : 0.0
        func mix(_ shift: UInt32) -> Double {
            let v = Double(h >> shift & 255) / 255
            return v + (end - v) * abs(amount)
        }
        return Color(red: mix(16), green: mix(8), blue: mix(0))
    }

    var isLight: Bool {
        let h = hex
        return Double(h >> 16 & 255) * 0.3 + Double(h >> 8 & 255) * 0.59 + Double(h & 255) * 0.11 > 140
    }
}

struct Skin: Identifiable {
    let id: String
    let body, lit, deep, key, keyLow, ink, pop: Color

    static let customID = "Custom"
    static let customKey = "customSkin"

    static let all: [Skin] = [
        Skin(id: "Raspberry", body: Color(hex: 0xD8446F), lit: Color(hex: 0xF0799A), deep: Color(hex: 0x9C2349),
             key: Color(hex: 0xFFF1E6), keyLow: Color(hex: 0xE0BFAE), ink: Color(hex: 0x33101F), pop: Color(hex: 0x2DE0C8)),
        Skin(id: "Lagoon", body: Color(hex: 0x1498A8), lit: Color(hex: 0x4CC3CD), deep: Color(hex: 0x0A626F),
             key: Color(hex: 0xFFF3DC), keyLow: Color(hex: 0xDCC79F), ink: Color(hex: 0x06303A), pop: Color(hex: 0xFF6B5E)),
        Skin(id: "Chalk", body: Color(hex: 0xD9D5D0), lit: .white, deep: Color(hex: 0x6E6862),
             key: Color(hex: 0xFFFFFF), keyLow: Color(hex: 0xA9A29B), ink: Color(hex: 0x23212B), pop: Color(hex: 0xFF7A5C)),
        Skin(id: "Plum", body: Color(hex: 0x43284F), lit: Color(hex: 0x6B477A), deep: Color(hex: 0x26132F),
             key: Color(hex: 0xFFB3A1), keyLow: Color(hex: 0xD67F70), ink: Color(hex: 0x26132F), pop: Color(hex: 0xFFE066)),
        Skin(id: "Moss", body: Color(hex: 0x5C7148), lit: Color(hex: 0x8AA071), deep: Color(hex: 0x36452A),
             key: Color(hex: 0xF4EBCF), keyLow: Color(hex: 0xC9BA8E), ink: Color(hex: 0x1F2A16), pop: Color(hex: 0xFFB23E))
    ]

    /// `custom` is three colours written as "body,buttons,accent" numbers.
    static func named(_ id: String, custom: String) -> Skin {
        if id == customID { return Skin(colors: parse(custom)) }
        return all.first { $0.id == id } ?? all[0]
    }

    static func parse(_ text: String) -> [Color] {
        let numbers = text.split(separator: ",").compactMap { UInt32($0) }
        return (numbers.count == 3 ? numbers : [0x2F5DA8, 0xFFF1E6, 0xFFC93C]).map { Color(hex: $0) }
    }

    static func write(_ colors: [Color]) -> String { colors.map { String($0.hex) }.joined(separator: ",") }

    private init(colors: [Color]) {
        self.init(id: Self.customID, body: colors[0], lit: colors[0].shaded(0.25), deep: colors[0].shaded(-0.4),
                  key: colors[1], keyLow: colors[1].shaded(-0.2), ink: colors[1].isLight ? Color(hex: 0x1C1A22) : .white, pop: colors[2])
    }

    init(id: String, body: Color, lit: Color, deep: Color, key: Color, keyLow: Color, ink: Color, pop: Color) {
        self.id = id
        self.body = body
        self.lit = lit
        self.deep = deep
        self.key = key
        self.keyLow = keyLow
        self.ink = ink
        self.pop = pop
    }

    /// Small controls, darker than the body they sit in.
    var dark: Color { deep.shaded(-0.55) }

    /// Readable text on the accent colour.
    var onPop: Color { pop.isLight ? .black : .white }
}
