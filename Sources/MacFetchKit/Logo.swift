import AppKit
import UniformTypeIdentifiers

public enum Cell: Sendable {
    case empty, top(RGB), bottom(RGB), both(RGB, RGB)
}

public enum LogoKind: Equatable, Sendable {
    case apple, appleSmall, icon, none, image(String), text(String)
}

let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "tiff", "webp", "icns"]

/// Maps a `--logo` / MACFETCH_LOGO value to a kind. Anything unknown is a file path.
public func resolveLogo(_ value: String) -> LogoKind {
    switch value {
    case "apple": return .apple
    case "apple-small": return .appleSmall
    case "icon": return .icon
    case "none": return .none
    default:
        let path = (value as NSString).expandingTildeInPath
        return imageExtensions.contains((path as NSString).pathExtension.lowercased()) ? .image(path) : .text(path)
    }
}

public enum Logo: Sendable {
    case cells([[Cell]])
    case stripes([String])      // ASCII Apple, six classic stripes
    case gradient([String])     // text without ESC: accent gradient
    case raw([String])          // text with the user's own colors

    var sourceLines: [String]? {
        switch self {
        case .cells: return nil
        case .stripes(let l), .gradient(let l), .raw(let l): return l
        }
    }

    public var width: Int {
        if case .cells(let rows) = self { return rows.first?.count ?? 0 }
        return sourceLines?.map(visibleWidth).max() ?? 0
    }

    /// Styled lines, each padded to `width` (default: this logo's width).
    /// `t` (0...1) is the intro timeline: stripe cycle and shimmer, or a scrolling gradient. nil is the static look.
    func lines(_ p: Painter, accent: RGB, width: Int? = nil, t: Double? = nil, band: Int? = nil) -> [String] {
        let w = width ?? self.width
        func pad(_ s: String) -> String { s + String(repeating: " ", count: max(0, w - visibleWidth(s))) }
        let sweep = t.map { -4 + $0 * Double(w + (sourceLines?.count ?? 0) + 8) }
        switch self {
        case .cells(let rows):
            guard let t, rows.count > 0 else { return rows.map { logoLine($0, p) } }
            let pos = -4 + t * Double(w + rows.count + 8)
            func lit(_ c: RGB, _ x: Int, _ y: Int) -> RGB { abs(Double(x + y) - pos) < 2 ? c.mixed(with: RGB(255, 255, 255), 0.45) : c }
            return rows.enumerated().map { y, row in
                logoLine(row.enumerated().map { x, cell -> Cell in
                    switch cell {
                    case .empty: return .empty
                    case .top(let a): return .top(lit(a, x, y))
                    case .bottom(let b): return .bottom(lit(b, x, y))
                    case .both(let a, let b): return .both(lit(a, x, y), lit(b, x, y))
                    }
                }, p)
            }
        case .stripes(let l):
            if let band { return l.enumerated().map { i, s in pad(p.paint(s, stripeColors[(stripeBand(row: i, of: l.count) + band) % 6], bold: true)) } }
            guard let t, let sweep else {
                return l.enumerated().map { i, s in pad(p.paint(s, stripeColors[stripeBand(row: i, of: l.count)], bold: true)) }
            }
            let k = stripeOffset(t)
            return l.enumerated().map { i, s in
                let base = stripeColors[(stripeBand(row: i, of: l.count) + k) % 6]
                var out = "", run = "", runLit = false
                func flush() { if !run.isEmpty { out += p.paint(run, runLit ? base.mixed(with: RGB(255, 255, 255), 0.45) : base, bold: true); run = "" } }
                for (x, ch) in s.enumerated() {
                    let on = abs(Double(x + i) - sweep) < 2
                    if on != runLit { flush(); runLit = on }
                    run.append(ch)
                }
                flush()
                return pad(out)
            }
        case .gradient(let l):
            let b = secondColor(accent)
            return l.enumerated().map { i, s in
                var pos = l.count > 1 ? Double(i) / Double(l.count - 1) : 0
                if let t {
                    // Triangle wave of period 2: scrolls A -> B -> A and lands on the static position at t = 1.
                    let x = (pos + 2 * (1 - easeOutCubic(t))).truncatingRemainder(dividingBy: 2)
                    pos = x <= 1 ? x : 2 - x
                }
                return pad(p.paint(s, accent.mixed(with: b, pos)))
            }
        case .raw(let l): return l.map { pad($0 + "\u{1b}[0m") }
        }
    }
}

let stripeColors = [0x61BB46, 0xFDB827, 0xF5821F, 0xE03A3E, 0x963D97, 0x009DDC].map { RGB(hex: UInt32($0)) }

public func stripeBand(row i: Int, of n: Int) -> Int { min(5, i * 6 / max(1, n)) }

func artLines(_ s: String) -> [String] { s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }

/// Builds the logo candidates for a choice, best first (apple falls back to apple-small when narrow).
func loadLogos(_ value: String, model: String?) -> [LogoSet] {
    var kind = resolveLogo(value)
    switch kind {
    case .image(let path):
        let url = URL(fileURLWithPath: path)
        if ["gif", "png", "webp"].contains(url.pathExtension.lowercased()), let f = loadImageFrames(url), f.frames.count > 1,
           let cells = renderImages(f.frames.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }, maxRows: 20) {
            return [LogoSet(frames: cells.map { .cells($0) }, delays: f.delays)]
        }
        if let img = NSImage(contentsOfFile: path), let c = renderImage(img, maxRows: 20) { return [LogoSet(.cells(c))] }
        kind = .apple
        FileHandle.standardError.write(Data("macfetch: cannot read logo \(value), using apple\n".utf8))
    case .text(let path):
        if let data = FileManager.default.contents(atPath: path), var s = String(data: data, encoding: .utf8) {
            if s.hasSuffix("\n") { s.removeLast() }
            let (frames, fps) = parseTextFrames(s)
            let height = frames.map(\.count).max() ?? 0
            let logos = frames.map { f -> Logo in
                let lines = f + Array(repeating: "", count: height - f.count)
                return s.contains("\u{1b}") ? .raw(lines) : .gradient(lines)
            }
            return [LogoSet(frames: logos, delays: Array(repeating: 1 / fps, count: logos.count))]
        }
        kind = .apple
        FileHandle.standardError.write(Data("macfetch: cannot read logo \(value), using apple\n".utf8))
    default: break
    }
    switch kind {
    case .apple: return [LogoSet(.stripes(artLines(appleArt))), LogoSet(.stripes(artLines(appleSmallArt)))]
    case .appleSmall: return [LogoSet(.stripes(artLines(appleSmallArt)))]
    case .icon: return deviceIcon(model: model).flatMap { renderImage($0, maxRows: nil) }.map { [LogoSet(.cells($0))] } ?? []
    default: return []
    }
}

/// This Mac's device icon, or the generic computer icon.
func deviceIcon(model: String?) -> NSImage? {
    let type = model.flatMap { UTType(tag: $0, tagClass: UTTagClass(rawValue: "com.apple.device-model-code"), conformingTo: nil) }
    return type.map { NSWorkspace.shared.icon(for: $0) } ?? NSImage(named: NSImage.computerName)
}

func renderImage(_ icon: NSImage, maxRows: Int?) -> [[Cell]]? { renderImages([icon], maxRows: maxRows)?.first }

/// Half-block cells for images: crop transparent edges (one box, the union over all images), 32 columns wide
/// (narrower when `maxRows` would be exceeded). Every image gets the same size.
func renderImages(_ icons: [NSImage], maxRows: Int?) -> [[[Cell]]]? {
    func bitmap(_ w: Int, _ h: Int, draw: (CGContext) -> Void) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let gc = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        gc.imageInterpolation = .high
        draw(gc.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    let big = 256
    var fulls: [NSBitmapImageRep] = []
    for icon in icons {
        guard let f = bitmap(big, big, draw: { _ in icon.draw(in: NSRect(x: 0, y: 0, width: big, height: big)) }) else { return nil }
        fulls.append(f)
    }
    var minX = big, minY = big, maxX = -1, maxY = -1
    for full in fulls {
        guard let data = full.bitmapData else { return nil }
        let stride = full.bytesPerRow
        for y in 0..<big { for x in 0..<big where data[y * stride + x * 4 + 3] > 25 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
    }
    guard maxX >= minX, maxY >= minY else { return nil }
    let box = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    let crops = fulls.compactMap { $0.cgImage?.cropping(to: box) }
    guard crops.count == fulls.count, let ref = crops.first else { return nil }

    var width = 32
    func rowsFor(_ w: Int) -> Int { max(1, (Int((Double(ref.height) * Double(w) / Double(ref.width)).rounded()) + 1) / 2) }
    if let maxRows, rowsFor(width) > maxRows { width = max(1, Int(Double(maxRows * 2) * Double(ref.width) / Double(ref.height))) }
    let rows = rowsFor(width)
    var result: [[[Cell]]] = []
    for crop in crops {
        guard let small = bitmap(width, rows * 2, draw: { cg in
            cg.interpolationQuality = .high
            cg.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: rows * 2))
        }) else { return nil }

        func px(_ x: Int, _ y: Int) -> (RGB, Bool) {
            guard let c = small.colorAt(x: x, y: y) else { return (RGB(0, 0, 0), false) }
            return (RGB(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded())),
                    c.alphaComponent * 255 > 110)
        }
        result.append((0..<rows).map { row in
            (0..<width).map { x in
                let (t, to) = px(x, row * 2), (b, bo) = px(x, row * 2 + 1)
                switch (to, bo) {
                case (true, true): return .both(t, b)
                case (true, false): return .top(t)
                case (false, true): return .bottom(b)
                default: return .empty
                }
            }
        })
    }
    return result
}
