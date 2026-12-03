import Foundation
import ImageIO
import Testing
@testable import AboutMacKit

@Test func barFillCount() {
    #expect(filledCells(0) == 0)
    #expect(filledCells(0.5) == 8)
    #expect(filledCells(1) == 16)
    #expect(filledCells(1.2) == 16)
}

@Test func gradientEndpoints() {
    #expect(gradientColor(0) == RGB(hex: 0x30D158))
    #expect(gradientColor(0.6) == RGB(hex: 0xFFD60A))
    #expect(gradientColor(1) == RGB(hex: 0xFF453A))
}

@Test func visibleWidthStripsSGR() {
    #expect(visibleWidth("\u{1b}[1;38;2;1;2;3mab\u{1b}[0m·c") == 4)
}

@Test func uptime() {
    #expect(formatUptime(0) == "0m")
    #expect(formatUptime(59 * 60) == "59m")
    #expect(formatUptime(3 * 3600 + 4 * 60) == "3h 4m")
    #expect(formatUptime(86400 + 5 * 60) == "1d 0h 5m")
}

@Test func displaysFromFixture() throws {
    let url = try #require(Bundle.module.url(forResource: "SPDisplaysDataType", withExtension: "json", subdirectory: "Fixtures"))
    let info = parseDisplays(try Data(contentsOf: url))
    #expect(info.metal == "Metal 4")
    #expect(info.displays == [
        Display(name: "Color LCD", width: 3456, height: 2234, hertz: 120, builtIn: true),
        Display(name: "DELL P2723D", width: 2560, height: 1440, hertz: 60, builtIn: false),
    ])
}

@Test func xterm256() {
    #expect(RGB(255, 0, 0).xterm256 == 196)
    #expect(RGB(128, 128, 128).xterm256 == 244)
}

@Test func signalBarCount() {
    #expect([-50, -60, -70, -80].map { signalBars(rssi: $0) } == [4, 3, 2, 1])
}

@Test func wifiLabels() {
    #expect(wifiLabel(phyRaw: 6, bandRaw: 3) == "Wi‑Fi 6E")
    #expect(wifiLabel(phyRaw: 6, bandRaw: 2) == "Wi‑Fi 6")
    #expect(wifiLabel(phyRaw: 5, bandRaw: 2) == "Wi‑Fi 5")
}

@Test func ssidParse() {
    #expect(parseSSID("  Foo : bar\n  SSID : Home Net\n") == "Home Net")
    #expect(parseSSID("  SSID : <redacted>\n") == nil)
}

@Test func stripeBands() {
    #expect((0..<18).map { stripeBand(row: $0, of: 18) } == (0..<18).map { $0 / 3 })
    #expect((0..<7).map { stripeBand(row: $0, of: 7) } == [0, 0, 1, 2, 3, 4, 5])
}

@Test func logoResolution() {
    #expect(resolveLogo("none") == .none)
    #expect(resolveLogo("apple") == .apple)
    #expect(resolveLogo("/x/a.PNG") == .image("/x/a.PNG"))
    #expect(resolveLogo("/x/a.txt") == .text("/x/a.txt"))
}

@Test func shortName() {
    #expect(userShortName("jane.doe@example.com") == "jane.doe")
    #expect(userShortName("alice") == "alice")
}

@Test func easingAndStripeOffset() {
    #expect(easeOutCubic(0) == 0)
    #expect(easeOutCubic(0.5) == 0.875)
    #expect(easeOutCubic(1) == 1)
    #expect(stripeOffset(0) == 12)
    #expect(stripeOffset(1) == 0)
}

@Test func revealKeepsSGR() {
    #expect(revealVisible("\u{1b}[31mabc\u{1b}[0m", 2) == "\u{1b}[31mab\u{1b}[0m")
}

@Test func fitLineClipsSafely() {
    #expect(fitLine("ab  ", columns: nil, ellipsis: true) == "ab")
    #expect(fitLine("\u{1b}[31mabcdef\u{1b}[0m", columns: 5, ellipsis: true) == "\u{1b}[31mabc…\u{1b}[0m")
    #expect(fitLine("\u{1b}[31mabcdef\u{1b}[0m", columns: 5, ellipsis: false) == "\u{1b}[31mabcd\u{1b}[0m")
}

@Test func textFrames() {
    let a = parseTextFrames("fps=12\nA\n---\nB\n  ---  \nC")
    #expect(a.frames == [["A"], ["B"], ["C"]])
    #expect(a.fps == 12)
    let b = parseTextFrames("A\nB")
    #expect(b.frames == [["A", "B"]])
    #expect(b.fps == 10)
}

@Test func gifFrameDelays() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("aboutmac-test-\(UUID().uuidString).gif")
    defer { try? FileManager.default.removeItem(at: url) }
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, 3, nil))
    for (i, d) in [0.05, 0.01, 0.2].enumerated() {
        let ctx = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: CGFloat(i) / 2, green: 0, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let props = [kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFUnclampedDelayTime as String: d,
                                                               kCGImagePropertyGIFDelayTime as String: d]]
        CGImageDestinationAddImage(dest, try #require(ctx.makeImage()), props as CFDictionary)
    }
    #expect(CGImageDestinationFinalize(dest))
    let f = try #require(loadImageFrames(url))
    #expect(f.frames.count == 3)
    #expect(f.delays.count == 3)
    #expect(zip(f.delays, [0.05, 0.1, 0.2]).allSatisfy { abs($0 - $1) < 0.001 })
}

@Test func cpuPercentFromTicks() {
    let a = CPUTicks(busy: 100, total: 1000), b = CPUTicks(busy: 130, total: 1100)
    #expect(cpuPercent(prev: a, cur: b) == 30)
    #expect(cpuPercent(prev: a, cur: a) == nil)
}

@Test func rateFormat() {
    #expect(formatRate(999) == "999 B/s")
    #expect(formatRate(1_200_000) == "1.2 MB/s")
    #expect(formatRate(84_000) == "84 KB/s")
}

@Test func tweenSteps() {
    #expect(tweenValue(from: 0.2, to: 0.6, elapsed: 0) == 0.2)
    #expect(abs(tweenValue(from: 0.2, to: 0.6, elapsed: 0.15) - (0.2 + 0.4 * 0.875)) < 1e-9)
    #expect(abs(tweenValue(from: 0.2, to: 0.6, elapsed: 0.3) - 0.6) < 1e-9)
}
