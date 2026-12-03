import Foundation

/// Width of `s` on screen: ANSI SGR escapes stripped, every glyph single-width.
public func visibleWidth(_ s: String) -> Int {
    var n = 0, it = s.makeIterator()
    while let c = it.next() {
        if c == "\u{1b}" { while let d = it.next(), d != "m" {} } else { n += 1 }
    }
    return n
}

public func formatUptime(_ seconds: Int) -> String {
    let m = seconds / 60 % 60, h = seconds / 3600 % 24, d = seconds / 86400
    if d > 0 { return "\(d)d \(h)h \(m)m" }
    return h > 0 ? "\(h)h \(m)m" : "\(m)m"
}

public let barCells = 16

public func filledCells(_ fraction: Double) -> Int {
    min(barCells, max(0, Int((fraction * Double(barCells)).rounded())))
}

/// Memory/Disk gradient: green at 0, yellow at 0.6, red at 1.
public func gradientColor(_ t: Double) -> RGB {
    t <= 0.6 ? Palette.green.mixed(with: Palette.yellow, t / 0.6)
             : Palette.yellow.mixed(with: Palette.red, (t - 0.6) / 0.4)
}

public func batteryColor(percent: Int) -> RGB {
    percent >= 50 ? Palette.green : percent >= 20 ? Palette.yellow : Palette.red
}

func gigabytes(_ bytes: Double, base: Double, decimals: Int) -> String {
    let v = bytes / (base * base * base)
    return decimals == 0 || v.rounded() == v ? String(Int(v.rounded())) : String(format: "%.\(decimals)f", v)
}
