import Foundation

public func easeOutCubic(_ t: Double) -> Double { 1 - pow(1 - clamp01(t), 3) }

func clamp01(_ t: Double) -> Double { min(1, max(0, t)) }

/// Stripe cycle offset: 12 at t = 0 (two full cycles), 0 at t = 1.
public func stripeOffset(_ t: Double) -> Int { Int(((1 - easeOutCubic(t)) * 12).rounded(.down)) }

nonisolated(unsafe) let sgrPattern: Regex<Substring> = /\u{1b}\[[0-9;]*m/

/// Keeps every SGR sequence and the first `n` visible characters.
public func revealVisible(_ s: String, _ n: Int) -> String {
    var out = "", seen = 0, i = s.startIndex
    while i < s.endIndex {
        if let m = s[i...].prefixMatch(of: sgrPattern) {
            out += s[m.range]
            i = m.range.upperBound
        } else {
            if seen < n { out.append(s[i]) }
            seen += 1
            i = s.index(after: i)
        }
    }
    return out
}

/// Trims trailing spaces (SGR-safe). With `columns` set, clips to `columns - 1` visible columns,
/// never cutting an escape sequence; `ellipsis` puts `…` in the last kept column of a clipped line.
/// A line with escapes ends with an SGR reset.
func fitLine(_ s: String, columns: Int?, ellipsis: Bool) -> String {
    var tokens: [(text: Substring, visible: Bool)] = []
    var i = s.startIndex
    while i < s.endIndex {
        if s[i] == "\u{1b}" {
            let j = s[i...].firstIndex(of: "m").map { s.index(after: $0) } ?? s.endIndex
            tokens.append((s[i..<j], false)); i = j
        } else {
            let j = s.index(after: i)
            tokens.append((s[i..<j], true)); i = j
        }
    }
    func trim() { while let l = tokens.last, !l.visible || l.text == " " { tokens.removeLast() } }
    trim()
    if let columns {
        let limit = max(0, columns - 1)
        if tokens.filter(\.visible).count > limit {
            let keep = ellipsis ? max(0, limit - 1) : limit
            var out: [(text: Substring, visible: Bool)] = [], seen = 0
            for t in tokens {
                if !t.visible { out.append(t) } else if seen < keep { out.append(t); seen += 1 }
            }
            tokens = out
            if !ellipsis { trim() } else if limit > 0 { tokens.append(("…", true)) }
        }
    }
    var r = tokens.map(\.text).joined()
    if r.contains("\u{1b}"), !r.hasSuffix("\u{1b}[0m") { r += "\u{1b}[0m" }
    return r
}

func finishLines(_ lines: [String], columns: Int, ellipsis: Bool) -> [String] {
    lines.map { fitLine($0, columns: columns > 0 ? columns : nil, ellipsis: ellipsis) }
}

/// Plays the intro animation. Returns false (nothing written) when it cannot run, so the caller prints the static output.
@MainActor
func animateIntro(report: Report, logos: [LogoSet], painter p: Painter, size: (cols: Int, rows: Int)) -> Bool {
    let finalInfo = infoLines(report, p)
    let set = pickLogo(logos, info: finalInfo, painter: p, columns: size.cols)
    let raw = layout(info: finalInfo, set: set, painter: p, accent: report.accent)
    let h = raw.count
    if size.rows > 0 && h >= size.rows { return false }
    if size.cols > 0 && raw.contains(where: { visibleWidth($0) > size.cols - 1 }) { return false }
    let finalLines = finishLines(raw, columns: size.cols, ellipsis: true)
    func block(_ lines: [String]) -> String { lines.map { "\r\u{1b}[2K" + $0 + "\n" }.joined() }

    let duration = set.map { $0.frames.count > 1 ? min(4, max(1.2, $0.loop)) : 1.2 } ?? 1.2
    func frame(_ e: Double, cols: Int) -> [String] {
        let t = min(e, 1.2) / 1.2
        let info = infoLines(report, p, t: t)
        guard let set else { return finishLines(info, columns: cols, ellipsis: false) }
        let rows = set.frames[set.frameIndex(at: e)].lines(p, accent: report.accent, width: set.width, t: t)
        return finishLines(joinColumns(info: info, logoRows: rows, width: set.width), columns: cols, ellipsis: false)
    }

    enterTerminal()
    defer { leaveTerminal() }
    writeOut("\u{1b}[?25l" + String(repeating: "\n", count: h) + "\u{1b}[\(h)A")
    let start = monotonicSeconds()
    var n = 0
    while monotonicSeconds() - start < duration {
        let now = terminalSize()
        if now != size {
            // Window changed: the cursor is at the top of the block, so clear it and lay out again for the new size.
            writeOut("\r\u{1b}[J")
            writeOut(compose(info: finalInfo, logos: logos, accent: report.accent, painter: p, columns: now.cols))
            return true
        }
        writeFrame(block(frame(monotonicSeconds() - start, cols: size.cols)) + "\u{1b}[\(h)A")
        n += 1
        let next = start + Double(n) / 30
        while true {
            let wait = next - monotonicSeconds()
            if wait <= 0 { break }
            let ev = pollEvent(timeout: wait)
            if !ev.keys.isEmpty {
                writeFrame(block(finalLines))
                return true
            }
            if ev.resized && terminalSize() != size { break }
        }
    }
    writeFrame(block(finalLines))
    return true
}
