import AppKit
import Darwin
import Foundation

func render(_ part: Part, _ p: Painter) -> String {
    switch part {
    case .value(let s): return s
    case .dim(let s): return p.paint(s, Palette.gray)
    case .dot(let c): return p.paint("●", c)
    case .tint(let s, let c): return p.paint(s, c)
    case .signal(let n):
        guard p.mode != .none else { return "" }
        return "▂▄▆█".enumerated().map { i, g in
            p.paint(String(g), i < n ? (n >= 3 ? Palette.green : n == 2 ? Palette.yellow : Palette.red) : Palette.empty)
        }.joined() + " "
    case .bar(let f, let kind):
        guard p.mode != .none else { return "" }
        let n = filledCells(f)
        let cells = (0..<barCells).map { i -> String in
            if i >= n { return p.paint("━", Palette.empty) }
            switch kind {
            case .gradient: return p.paint("━", gradientColor(Double(i) / Double(barCells - 1)))
            case .battery(let pct): return p.paint("━", batteryColor(percent: pct))
            }
        }
        return cells.joined() + "  "
    }
}

func logoLine(_ cells: [Cell], _ p: Painter) -> String {
    cells.map { cell -> String in
        func sgr(_ codes: String, _ g: String) -> String { "\u{1b}[\(codes)m\(g)\u{1b}[0m" }
        switch cell {
        case .empty: return " "
        case .top(let t): return sgr(p.code(t), "▀")
        case .bottom(let b): return sgr(p.code(b), "▄")
        case .both(let t, let b): return sgr(p.code(t) + ";" + p.code(b, bg: true), "▀")
        }
    }.joined() + "\u{1b}[0m"
}

/// Builds the info block (header, separator, rows, footer) as styled lines.
/// `t` (0...1) is the intro timeline; nil gives the final, static block.
func infoLines(_ r: Report, _ p: Painter, t: Double? = nil) -> [String] {
    let b = secondColor(r.accent)
    let headerWidth = r.user.count + 1 + r.host.count
    let sepCount = t.map { min(headerWidth, Int(Double(headerWidth) * clamp01($0 / 0.4))) } ?? headerWidth
    var lines = [
        p.paint(r.user, r.accent, bold: true) + p.paint("@", Palette.gray) + p.paint(r.host, nil, bold: true),
        (0..<sepCount).map { i in
            p.paint("─", r.accent.mixed(with: b, headerWidth > 1 ? Double(i) / Double(headerWidth - 1) : 0))
        }.joined(),
    ]
    let pad = (r.rows.map { $0.label.count }.max() ?? 0) + 2
    for (i, row) in r.rows.enumerated() {
        let appear = 0.05 + Double(i) * 0.035
        if let t, t < appear { lines += row.lines.map { _ in "" }; continue }
        let tt = r.rows.count > 1 ? Double(i) / Double(r.rows.count - 1) : 0
        let label = p.paint(row.label, r.accent.mixed(with: b, tt), bold: true)
        for (j, line) in row.lines.enumerated() {
            let prefix = j == 0 ? label + String(repeating: " ", count: pad - row.label.count) : String(repeating: " ", count: pad)
            lines.append(prefix + (t.map { animatedValue(line, p, t: $0, appear: appear) } ?? line.map { render($0, p) }.joined()))
        }
    }
    if p.mode != .none {
        lines.append("")
        let n = t.map { $0 < 0.6 ? 0 : min(Palette.dots.count, Int((($0 - 0.6) / 0.3) * Double(Palette.dots.count)) + 1) } ?? Palette.dots.count
        lines.append(Palette.dots.prefix(n).map { p.paint("●", $0) }.joined(separator: " "))
    }
    return lines
}

/// One row line during the intro: the bar fills 0.15...0.8 (percent counts with it), the text reveals over 0.15 s.
func animatedValue(_ parts: [Part], _ p: Painter, t: Double, appear: Double) -> String {
    let e = easeOutCubic((t - 0.15) / 0.65)
    let hasBar = parts.contains { if case .bar = $0 { true } else { false } }
    var bar = "", rest: [String] = []
    for part in parts {
        switch part {
        case .bar(let f, let k): bar = render(.bar(f * e, k), p)
        case .value(let s) where hasBar && s.hasSuffix("%") && Int(s.dropLast()) != nil:
            rest.append(render(.value("\(Int((Double(Int(s.dropLast())!) * e).rounded()))%"), p))
        default: rest.append(render(part, p))
        }
    }
    let text = rest.joined()
    return bar + revealVisible(text, Int(Double(visibleWidth(text)) * clamp01((t - appear) / 0.125)))
}

/// The first logo that fits the terminal (one column is kept free), else nil.
func pickLogo(_ logos: [LogoSet], info: [String], painter p: Painter, columns: Int) -> LogoSet? {
    let widest = info.map(visibleWidth).max() ?? 0
    guard p.mode != .none else { return nil }
    return logos.first { $0.width > 0 && (columns == 0 || columns - 1 >= $0.width + 3 + widest) }
}

/// Joins logo rows and info (each vertically centered).
func joinColumns(info: [String], logoRows rows: [String], width: Int) -> [String] {
    let total = max(rows.count, info.count)
    let logoTop = (total - rows.count) / 2, infoTop = (total - info.count) / 2
    let blank = String(repeating: " ", count: width)
    return (0..<total).map { i in
        let l = rows.indices.contains(i - logoTop) && i >= logoTop ? rows[i - logoTop] : blank
        let t = info.indices.contains(i - infoTop) && i >= infoTop ? info[i - infoTop] : ""
        return t.isEmpty ? l : l + "   " + t
    }
}

func layout(info: [String], set: LogoSet?, painter p: Painter, accent: RGB) -> [String] {
    guard let set else { return info }
    return joinColumns(info: info, logoRows: set.frames[0].lines(p, accent: accent, width: set.width), width: set.width)
}

/// Final output: logo and info joined, trailing spaces trimmed, clipped to the terminal width (0 = never clip).
func compose(info: [String], logos: [LogoSet], accent: RGB, painter p: Painter, columns: Int) -> String {
    let lines = layout(info: info, set: pickLogo(logos, info: info, painter: p, columns: columns), painter: p, accent: accent)
    return finishLines(lines, columns: columns, ellipsis: true).joined(separator: "\n") + "\n"
}

let usage = """
usage: macfetch [--logo <value>] [--no-logo] [--animate] [--no-animate] [--live] [--copy] [--help] [--version]

--logo values (or env MACFETCH_LOGO; the flag wins):
  apple        ASCII Apple in the six classic stripes (default)
  apple-small  smaller ASCII Apple
  icon         this Mac's device icon
  none         no logo (same as --no-logo)
  <path>       an image (png, jpg, jpeg, heic, gif, tiff, webp, icns) or a text file;
               text with ANSI colors is printed as is, plain text gets the accent gradient
               An animated GIF, APNG or WebP plays with --animate. A text file split by lines of --- is
               an animated logo (first line fps=N sets the rate, default 10).

--animate (or env MACFETCH_ANIMATE=1) plays a short intro on a color terminal. --no-animate wins.
--live keeps running like top on a color terminal (alternate screen): memory, CPU, traffic and the rest refresh,
  bars ease to new values, animated logos loop. q, Esc or Ctrl-C quits.
--copy copies the plain report (no colors, logo or bars) to the clipboard, then prints as usual.

Wi-Fi shows the SSID only when macOS exposes it. To allow it: sudo ipconfig setverbose 1
"""

@MainActor
public func runMacFetch(_ args: [String]) async -> Int32 {
    var choice = ProcessInfo.processInfo.environment["MACFETCH_LOGO"].flatMap { $0.isEmpty ? nil : $0 } ?? "apple"
    var animate = ProcessInfo.processInfo.environment["MACFETCH_ANIMATE"] == "1", noAnimate = false
    var live = false
    var copy = false
    var it = args.dropFirst().makeIterator()
    while let a = it.next() {
        switch a {
        case "--no-logo": choice = "none"
        case "--animate": animate = true
        case "--no-animate": noAnimate = true
        case "--live": live = true
        case "--copy": copy = true
        case "--logo":
            guard let v = it.next() else { FileHandle.standardError.write(Data((usage + "\n").utf8)); return 2 }
            choice = v
        case "--version": print("macfetch 0.3.0"); return 0
        case "--help": print(usage); return 0
        default: FileHandle.standardError.write(Data((usage + "\n").utf8)); return 2
        }
    }
    let painter = Painter.detect(isTTY: isatty(STDOUT_FILENO) != 0, env: ProcessInfo.processInfo.environment)
    if live && painter.mode == .none {
        FileHandle.standardError.write(Data("macfetch: --live needs a color terminal\n".utf8))
        return 2
    }
    // No-color or non-TTY output never has a logo, so skip loading it.
    let (report, logos) = await collect(logo: painter.mode == .none ? "none" : choice)
    let plain = Painter(mode: .none)
    let copied = copy ? copyToClipboard(compose(info: infoLines(report, plain), logos: [], accent: report.accent, painter: plain, columns: 0)) : true
    if live {
        _ = runLive(report: report, logos: logos, painter: painter)
        return copyNote(copy: copy, ok: copied)
    }
    let size = terminalSize()
    if animate && !noAnimate && painter.mode != .none && animateIntro(report: report, logos: logos, painter: painter, size: size) { return copyNote(copy: copy, ok: copied) }
    print(compose(info: infoLines(report, painter), logos: logos, accent: report.accent, painter: painter, columns: size.cols), terminator: "")
    return copyNote(copy: copy, ok: copied)
}

func copyToClipboard(_ text: String) -> Bool {
    NSPasteboard.general.clearContents()
    return NSPasteboard.general.setString(text, forType: .string)
}

/// The stderr line after `--copy`; the exit code is 1 when the clipboard write failed.
func copyNote(copy: Bool, ok: Bool) -> Int32 {
    guard copy else { return 0 }
    let p = Painter.detect(isTTY: isatty(STDERR_FILENO) != 0, env: ProcessInfo.processInfo.environment)
    let msg = ok ? p.paint("✓ Copied to clipboard", Palette.gray) : "macfetch: could not write to the clipboard"
    FileHandle.standardError.write(Data((msg + "\n").utf8))
    return ok ? 0 : 1
}
