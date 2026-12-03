import Foundation

public struct RGB: Equatable, Sendable {
    public var r: Int, g: Int, b: Int
    public init(_ r: Int, _ g: Int, _ b: Int) { self.r = r; self.g = g; self.b = b }
    public init(hex: UInt32) { self.init(Int(hex >> 16) & 255, Int(hex >> 8) & 255, Int(hex) & 255) }

    public func mixed(with o: RGB, _ t: Double) -> RGB {
        func m(_ a: Int, _ b: Int) -> Int { Int((Double(a) + (Double(b) - Double(a)) * t).rounded()) }
        return RGB(m(r, o.r), m(g, o.g), m(b, o.b))
    }

    /// Nearest xterm-256 color: 6x6x6 cube (16...231) or gray ramp (232...255).
    public var xterm256: Int {
        let levels = [0, 95, 135, 175, 215, 255]
        func nearest(_ v: Int) -> Int { levels.indices.min { abs(levels[$0] - v) < abs(levels[$1] - v) }! }
        let (ri, gi, bi) = (nearest(r), nearest(g), nearest(b))
        func d(_ a: RGB) -> Int { (a.r - r) * (a.r - r) + (a.g - g) * (a.g - g) + (a.b - b) * (a.b - b) }
        let cube = d(RGB(levels[ri], levels[gi], levels[bi]))
        let avg = (r + g + b) / 3
        let gi2 = min(23, max(0, (avg - 8 + 5) / 10))
        let gv = 8 + 10 * gi2
        return d(RGB(gv, gv, gv)) < cube ? 232 + gi2 : 16 + 36 * ri + 6 * gi + bi
    }
}

enum Palette {
    static let gray = RGB(hex: 0x8E8E93)
    static let empty = RGB(hex: 0x3A3A3C)
    static let green = RGB(hex: 0x30D158)
    static let yellow = RGB(hex: 0xFFD60A)
    static let red = RGB(hex: 0xFF453A)
    static let dots = [0xFF453A, 0xFF9F0A, 0xFFD60A, 0x30D158, 0x63E6E2, 0x40CBE0,
                       0x64D2FF, 0x0A84FF, 0x5E5CE6, 0xBF5AF2, 0xFF375F].map { RGB(hex: UInt32($0)) }
}

public struct Painter: Sendable {
    public enum Mode: Sendable { case none, truecolor, ansi256 }
    public var mode: Mode
    public init(mode: Mode) { self.mode = mode }

    public static func detect(isTTY: Bool, env: [String: String]) -> Painter {
        guard isTTY, env["NO_COLOR"] == nil else { return Painter(mode: .none) }
        let ct = env["COLORTERM"] ?? ""
        return Painter(mode: ct == "truecolor" || ct == "24bit" ? .truecolor : .ansi256)
    }

    func code(_ c: RGB, bg: Bool = false) -> String {
        let base = bg ? 48 : 38
        return mode == .truecolor ? "\(base);2;\(c.r);\(c.g);\(c.b)" : "\(base);5;\(c.xterm256)"
    }

    func paint(_ s: String, _ c: RGB? = nil, bold: Bool = false) -> String {
        guard mode != .none, bold || c != nil else { return s }
        var codes: [String] = []
        if bold { codes.append("1") }
        if let c { codes.append(code(c)) }
        return "\u{1b}[\(codes.joined(separator: ";"))m\(s)\u{1b}[0m"
    }
}
