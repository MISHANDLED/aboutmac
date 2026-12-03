import AppKit
import ImageIO

/// A logo with one or more frames. Single-frame logos have one entry.
public struct LogoSet: Sendable {
    var frames: [Logo]
    var delays: [Double]

    init(_ logo: Logo) { frames = [logo]; delays = [0.1] }
    init(frames: [Logo], delays: [Double]) { self.frames = frames; self.delays = delays }

    var width: Int { frames.map(\.width).max() ?? 0 }
    var loop: Double { delays.reduce(0, +) }

    func frameIndex(at elapsed: Double) -> Int {
        guard frames.count > 1, loop > 0 else { return 0 }
        var x = elapsed.truncatingRemainder(dividingBy: loop)
        for (i, d) in delays.enumerated() {
            if x < d { return i }
            x -= d
        }
        return 0
    }
}

/// Splits a text logo on lines that are exactly `---`. An optional first line `fps=N` (1...60) sets the rate.
public func parseTextFrames(_ s: String) -> (frames: [[String]], fps: Double) {
    var lines = s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    var fps = 10.0
    if let first = lines.first, let m = first.wholeMatch(of: /fps=(\d+)/) {
        if let n = Int(m.1), (1...60).contains(n) { fps = Double(n) }
        lines.removeFirst()
    }
    var frames: [[String]] = [[]]
    for line in lines {
        if line.trimmingCharacters(in: .whitespaces) == "---" { frames.append([]) } else { frames[frames.count - 1].append(line) }
    }
    if frames.count > 1, frames[frames.count - 1].isEmpty { frames.removeLast() }
    return (frames, fps)
}

/// All frames of a GIF, APNG or WebP with their delays in seconds (under 0.02 s becomes 0.1 s).
/// More than 120 frames: 120 evenly spaced ones, delays scaled to keep the total time.
public func loadImageFrames(_ url: URL) -> (frames: [CGImage], delays: [Double])? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let count = CGImageSourceGetCount(src)
    guard count > 0 else { return nil }
    let keys = [(kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
                (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
                (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime)]
    func delay(_ i: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [String: Any] else { return 0.1 }
        for (dict, unclamped, clamped) in keys {
            guard let d = props[dict as String] as? [String: Any] else { continue }
            if let v = (d[unclamped as String] as? Double) ?? (d[clamped as String] as? Double) { return v < 0.02 ? 0.1 : v }
        }
        return 0.1
    }
    let picks = count > 120 ? (0..<120).map { $0 * count / 120 } : Array(0..<count)
    let scale = count > 120 ? Double(count) / 120 : 1
    var frames: [CGImage] = [], delays: [Double] = []
    for i in picks {
        guard let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { return nil }
        frames.append(img)
        delays.append(delay(i) * scale)
    }
    return (frames, delays)
}
