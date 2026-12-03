import CoreWLAN
import Darwin
import Foundation

// `--live`: samplers (CPU, traffic), bar tween, and the redraw loop on the alternate screen.

public struct CPUTicks: Equatable, Sendable {
    public var busy: UInt64, total: UInt64
    public init(busy: UInt64, total: UInt64) { self.busy = busy; self.total = total }
}

/// busy = user + system + nice, total = busy + idle, summed over all cores.
func cpuTicks() -> CPUTicks? {
    var count: natural_t = 0, info: processor_info_array_t?, size: mach_msg_type_number_t = 0
    guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS, let info else { return nil }
    defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(size) * vm_size_t(MemoryLayout<integer_t>.size)) }
    var busy: UInt64 = 0, idle: UInt64 = 0
    for i in 0..<Int(count) {
        func tick(_ s: Int32) -> UInt64 { UInt64(UInt32(bitPattern: info[i * Int(CPU_STATE_MAX) + Int(s)])) }
        busy += tick(CPU_STATE_USER) + tick(CPU_STATE_SYSTEM) + tick(CPU_STATE_NICE)
        idle += tick(CPU_STATE_IDLE)
    }
    return CPUTicks(busy: busy, total: busy + idle)
}

/// Busy percent between two samples; nil when no ticks passed.
public func cpuPercent(prev: CPUTicks, cur: CPUTicks) -> Double? {
    guard cur.total > prev.total, cur.busy >= prev.busy else { return nil }
    return Double(cur.busy - prev.busy) / Double(cur.total - prev.total) * 100
}

/// Bytes per second as `999 B/s`, `84 KB/s`, `1.2 MB/s` (1000-based, one decimal under 10).
public func formatRate(_ bytesPerSecond: Double) -> String {
    let units = ["B", "KB", "MB", "GB"]
    var v = max(0, bytesPerSecond), u = 0
    while u < units.count - 1 && v >= 999.5 { v /= 1000; u += 1 }
    return (u > 0 && v < 9.95 ? String(format: "%.1f", v) : String(Int(v.rounded()))) + " \(units[u])/s"
}

/// Rx and tx byte counters (32-bit, they wrap) of an interface from its AF_LINK entry.
func interfaceBytes(_ name: String) -> (rx: UInt32, tx: UInt32)? {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return nil }
    defer { freeifaddrs(list) }
    var p = list
    while let ifa = p?.pointee {
        defer { p = ifa.ifa_next }
        guard String(cString: ifa.ifa_name) == name, let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_LINK),
              let data = ifa.ifa_data else { continue }
        let d = data.assumingMemoryBound(to: if_data.self).pointee
        return (d.ifi_ibytes, d.ifi_obytes)
    }
    return nil
}

public func tweenValue(from: Double, to: Double, elapsed: Double) -> Double { from + (to - from) * easeOutCubic(elapsed / 0.3) }

struct Tween {
    var from: Double, to: Double, start: Double
    func value(at now: Double) -> Double { tweenValue(from: from, to: to, elapsed: now - start) }
    func active(at now: Double) -> Bool { now - start < 0.3 }
}

/// Holds the rows of the first report and refreshes the live ones: 1 s (memory, battery, uptime, Wi-Fi,
/// Local IP, CPU, Traffic) and 10 s (disk). Everything else stays as collected at start.
@MainActor
final class LiveSampler {
    let base: [Row], accent: RGB
    let iface = CWWiFiClient.shared().interface()     // one interface for every tick
    var fresh: [String: Row] = [:], memory: [Row]
    let batteryTail: [Part]
    var cpuPrev: CPUTicks?, cpu: Double?
    var net: (name: String, rx: UInt32, tx: UInt32, time: Double)?, rate: (down: Double, up: Double)?
    var updated = ""
    var ssidAt = -100.0, ssid: String?

    init(base: [Row], accent: RGB) {
        self.base = base; self.accent = accent
        memory = base.filter { $0.label == "Memory" || $0.label == "Swap" }
        for r in base { fresh[r.label] = r }
        batteryTail = Array(fresh["Battery"]?.lines[0].dropFirst(4) ?? [])
    }

    func tick(now: Double, disk: Bool) {
        let m = memoryRows()
        if !m.isEmpty { memory = m }
        if disk, let r = diskRow() { fresh["Disk"] = r }
        if var r = batteryRow(power: nil) { r.lines[0] += batteryTail; fresh["Battery"] = r }
        if let r = uptimeRow() { fresh["Uptime"] = r }
        if let r = wifiRow(iface, ssidFallback: { name in
            if now - self.ssidAt >= 10 { self.ssid = ipconfigSSID(name); self.ssidAt = now }     // a subprocess: every 10 s
            return self.ssid
        }) { fresh["Wi‑Fi"] = r }
        if let r = localIPRow() { fresh["Local IP"] = r }
        if let cur = cpuTicks() {
            cpu = cpuPrev.flatMap { cpuPercent(prev: $0, cur: cur) }
            cpuPrev = cur
        }
        if let name = primaryInterface(), let b = interfaceBytes(name) {
            if let o = net, o.name == name, now > o.time {
                let dt = now - o.time
                rate = (Double(b.rx &- o.rx) / dt, Double(b.tx &- o.tx) / dt)
            } else { rate = nil }
            net = (name, b.rx, b.tx, now)
        }
        var t = time(nil), tmv = tm(), buf = [CChar](repeating: 0, count: 16)
        localtime_r(&t, &tmv)
        strftime(&buf, buf.count, "%H:%M:%S", &tmv)
        updated = cString(buf)
    }

    func cpuRow() -> Row {
        var parts: [Part] = []
        if let c = cpu { parts += [.bar(c / 100, .gradient), .value("\(Int(c.rounded()))%"), sep()] }
        var load = [Double](repeating: 0, count: 1)
        parts.append(.value(getloadavg(&load, 1) == 1 ? "load " + String(format: "%.2f", load[0]) : "…"))
        return Row(label: "CPU", lines: [parts])
    }

    func trafficRow() -> Row {
        guard let r = rate else { return Row(label: "Traffic", lines: [[.value("…")]]) }
        return Row(label: "Traffic", lines: [[.tint("↓", accent), .value(" " + formatRate(r.down)), sep(),
                                              .tint("↑", accent), .value(" " + formatRate(r.up))]])
    }

    func rows() -> [Row] {
        var out: [Row] = []
        let cpuAfter = base.contains { $0.label == "GPU" } ? "GPU" : "Chip"
        let netAfter = base.contains { $0.label == "Wi‑Fi" } ? "Wi‑Fi" : "Local IP"
        for r in base {
            switch r.label {
            case "Memory": out += memory
            case "Swap": break
            default: out.append(fresh[r.label] ?? r)
            }
            if r.label == cpuAfter { out.append(cpuRow()) }
            if r.label == netAfter { out.append(trafficRow()) }
        }
        return out
    }
}

private func isQuit(_ keys: [UInt8]) -> Bool {
    keys == [0x1b] || keys.contains { $0 == 3 || $0 == 0x71 || $0 == 0x51 }
}

@MainActor
func runLive(report: Report, logos: [LogoSet], painter p: Painter) -> Int32 {
    let sampler = LiveSampler(base: report.rows, accent: report.accent)
    enterTerminal(restore: "\u{1b}[?25h\u{1b}[?1049l")
    defer { leaveTerminal() }
    writeOut("\u{1b}[?1049h\u{1b}[?25l")

    let start = monotonicSeconds()
    var tweens: [String: Tween] = [:]
    var nextTick = start, tickCount = 0
    var lastSize = (cols: 0, rows: 0), lastOut = ""
    var motion: (frames: Bool, bands: Bool) = (false, false)
    var logoCache: [String: [String]] = [:]     // logo rows per (width, frame, band): at most a few dozen

    func draw(now: Double, force: Bool) {
        var size = terminalSize()
        if size.cols < 1 || size.rows < 1 { size = (80, 24) }
        let resized = size != lastSize
        var rep = report
        rep.rows = sampler.rows().map { row in
            var row = row
            if case .bar(_, let k)? = row.lines.first?.first, let tw = tweens[row.label] { row.lines[0][0] = .bar(tw.value(at: now), k) }
            return row
        }
        let info = infoLines(rep, p) + [p.paint("q quit · updated \(sampler.updated)", Palette.gray)]
        let width = max(1, size.cols - 2)      // 2 blank columns of margin
        let el = now - start
        func lay(_ set: LogoSet?) -> [String] {
            guard let set else { return info }
            let idx = set.frameIndex(at: el), band = Int(el / 0.5) % 6
            let key = "\(set.width)-\(idx)-\(band)"
            if logoCache[key] == nil { logoCache[key] = set.frames[idx].lines(p, accent: report.accent, width: set.width, band: band) }
            let rows = logoCache[key]!
            return joinColumns(info: info, logoRows: rows, width: set.width)
        }
        var set = pickLogo(logos, info: info, painter: p, columns: width)
        var lines = lay(set)
        if lines.count > size.rows - 1 { set = nil; lines = info }     // 1 blank row on top
        // A chosen logo already fits (pickLogo keeps width - 1 columns), so only info-only lines need clipping.
        lines = lines.prefix(max(0, size.rows - 1)).map { set == nil ? fitLine($0, columns: width, ellipsis: true) : $0 }
        motion = (set.map { $0.frames.count > 1 } ?? false, set.map { if case .stripes = $0.frames[0] { true } else { false } } ?? false)
        let out = "\u{1b}[K\r\n" + lines.map { "  " + $0 + "\u{1b}[K" }.joined(separator: "\r\n")
        guard force || resized || out != lastOut else { return }
        lastOut = out; lastSize = size
        writeFrame((resized ? "\u{1b}[2J" : "") + "\u{1b}[H" + out + "\u{1b}[J")
    }

    var dirty = true
    while true {
        let now = monotonicSeconds()
        if now >= nextTick {
            sampler.tick(now: now, disk: tickCount % 10 == 0)
            tickCount += 1
            nextTick = max(nextTick + 1, now + 0.5)
            for row in sampler.rows() {
                guard case .bar(let f, _)? = row.lines.first?.first else { continue }
                if let tw = tweens[row.label] {
                    if abs(f - tw.to) > 1e-9 { tweens[row.label] = Tween(from: tw.value(at: now), to: f, start: now) }
                } else { tweens[row.label] = Tween(from: f, to: f, start: -1) }
            }
            dirty = true
        }
        draw(now: now, force: dirty)
        dirty = false
        var wake = nextTick
        if tweens.values.contains(where: { $0.active(at: now) }) || motion.frames { wake = min(wake, now + 0.05) }
        if motion.bands { wake = min(wake, start + (floor((now - start) / 0.5) + 1) * 0.5) }
        let ev = pollEvent(timeout: wake - monotonicSeconds())
        if isQuit(ev.keys) { return 0 }
        if ev.resized { dirty = true }
    }
}
