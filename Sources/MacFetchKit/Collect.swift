import AppKit
import Foundation
import SystemConfiguration

public enum BarKind: Sendable { case gradient, battery(Int) }
public enum Part: Sendable {
    case value(String), dim(String), bar(Double, BarKind), dot(RGB), signal(Int), tint(String, RGB)
}
public struct Row: Sendable {
    public var label: String
    public var lines: [[Part]]
}

public struct Report: Sendable {
    public var user: String
    public var host: String
    public var rows: [Row]
    public var accent: RGB
}

let marketingNames = [11: "Big Sur", 12: "Monterey", 13: "Ventura", 14: "Sonoma", 15: "Sequoia", 26: "Tahoe"]
let terminalNames = ["Apple_Terminal": "Terminal", "iTerm.app": "iTerm2", "vscode": "VS Code",
                     "ghostty": "Ghostty", "WezTerm": "WezTerm", "rex": "Rex"]
let accentNames = [-1: "Graphite", 0: "Red", 1: "Orange", 2: "Yellow", 3: "Green", 4: "Blue", 5: "Purple", 6: "Pink"]

/// Directory accounts log in as user@domain: keep the part before the first @.
public func userShortName(_ login: String) -> String { String(login.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).first ?? "") }

func sep() -> Part { .dim(" · ") }

func accentColor() -> RGB {
    guard let c = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return RGB(hex: 0x0A84FF) }
    return RGB(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
}

/// Accent rotated +60 degrees in hue, same saturation and brightness.
func secondColor(_ a: RGB) -> RGB {
    var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, al: CGFloat = 0
    NSColor(srgbRed: CGFloat(a.r) / 255, green: CGFloat(a.g) / 255, blue: CGFloat(a.b) / 255, alpha: 1)
        .getHue(&h, saturation: &s, brightness: &b, alpha: &al)
    guard let c = NSColor(hue: (h + 1.0 / 6).truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: 1)
        .usingColorSpace(.sRGB) else { return a }
    return RGB(Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
}

func osRow() -> Row? {
    let v = ProcessInfo.processInfo.operatingSystemVersion
    var ver = "\(v.majorVersion).\(v.minorVersion)"
    if v.patchVersion > 0 { ver += ".\(v.patchVersion)" }
    var parts: [Part] = [.value("macOS " + (marketingNames[v.majorVersion].map { $0 + " " } ?? "") + ver)]
    if let b = sysctlString("kern.osversion") { parts.append(.dim(" (\(b))")) }
    if let d = sysctlString("kern.osrelease") { parts += [sep(), .value("Darwin \(d)")] }
    return Row(label: "OS", lines: [parts])
}

func hostRow(hardware: Data?) -> Row? {
    var name = productName()
    if name == nil, let hardware,
       let root = (try? JSONSerialization.jsonObject(with: hardware)) as? [String: Any],
       let item = (root["SPHardwareDataType"] as? [[String: Any]])?.first {
        name = item["machine_name"] as? String
    }
    var parts: [Part] = name.map { [.value($0)] } ?? []
    if let m = sysctlString("hw.model") { parts += (parts.isEmpty ? [] : [sep()]) + [.dim(m)] }
    return parts.isEmpty ? nil : Row(label: "Host", lines: [parts])
}

func chipRow() -> Row? {
    guard let brand = sysctlString("machdep.cpu.brand_string") else { return nil }
    var parts: [Part] = [.value(brand)]
    if let n = sysctlInt("hw.ncpu") {
        var s = "\(n) cores"
        if let p = sysctlInt("hw.perflevel0.physicalcpu"), let e = sysctlInt("hw.perflevel1.physicalcpu") { s += " (\(p)P + \(e)E)" }
        parts += [sep(), .value(s)]
    }
    return Row(label: "Chip", lines: [parts])
}

func gpuRow(metal: String?) -> Row? {
    var parts: [Part] = gpuCores().map { [.value("\($0) cores")] } ?? []
    if let metal { parts += (parts.isEmpty ? [] : [sep()]) + [.value(metal)] }
    return parts.isEmpty ? nil : Row(label: "GPU", lines: [parts])
}

func memoryRows() -> [Row] {
    var rows: [Row] = []
    if let m = memoryUsage(), m.total > 0 {
        let f = m.used / m.total
        rows.append(Row(label: "Memory", lines: [[
            .bar(f, .gradient),
            .value("\(gigabytes(m.used, base: 1024, decimals: 1)) / \(gigabytes(m.total, base: 1024, decimals: 1))"),
            .dim(" GB"), sep(), .value("\(Int((f * 100).rounded()))%"),
        ]]))
    }
    if let s = swapUsage() {
        rows.append(Row(label: "Swap", lines: [[
            .value("\(gigabytes(s.used, base: 1024, decimals: 1)) / \(gigabytes(s.total, base: 1024, decimals: 1))"), .dim(" GB"),
        ]]))
    }
    return rows
}

func diskRow() -> Row? {
    guard let d = diskUsage() else { return nil }
    let f = d.used / d.total
    var parts: [Part] = [
        .bar(f, .gradient),
        .value("\(gigabytes(d.used, base: 1000, decimals: 0)) / \(gigabytes(d.total, base: 1000, decimals: 0))"),
        .dim(" GB"), sep(), .value("\(Int((f * 100).rounded()))%"),
    ]
    if let n = d.name { parts += [sep(), .dim(n)] }
    return Row(label: "Disk", lines: [parts])
}

func batteryRow(power: Data?) -> Row? {
    guard let b = powerSource() else { return nil }
    var parts: [Part] = [.bar(Double(b.percent) / 100, .battery(b.percent)), .value("\(b.percent)%"),
                         sep(), .value(b.charging ? "charging" : b.onAC ? "on AC" : "on battery")]
    let h = power.map(parseBatteryHealth) ?? (cycles: nil, health: nil)
    if let c = h.cycles { parts += [sep(), .value("\(c)"), .dim(" cycles")] }
    if let m = h.health { parts += [sep(), .value(m), .dim(" health")] }
    return Row(label: "Battery", lines: [parts])
}

func displayRow(_ displays: [Display]) -> Row? {
    guard !displays.isEmpty else { return nil }
    let lines = displays.map { d -> [Part] in
        var parts: [Part] = [.value(d.name), sep(), .value("\(d.width)×\(d.height)")]
        if let hz = d.hertz { parts += [.value(" @ \(hz)"), .dim(" Hz")] }
        if d.builtIn { parts += [sep(), .dim("built-in")] }
        return parts
    }
    return Row(label: "Display", lines: lines)
}

func uptimeRow() -> Row? {
    guard let t = sysctlStruct("kern.boottime", timeval()) else { return nil }
    return Row(label: "Uptime", lines: [[.value(formatUptime(max(0, Int(Date().timeIntervalSince1970) - Int(t.tv_sec))))]])
}

func shellRow() -> Row? {
    guard let path = ProcessInfo.processInfo.environment["SHELL"], !path.isEmpty else { return nil }
    var s = (path as NSString).lastPathComponent
    if let out = runCapture(path, ["--version"], timeout: 0.3),
       let v = String(decoding: out, as: UTF8.self).firstMatch(of: /\d+(\.\d+)+/) {
        s += " \(v.0)"
    }
    return Row(label: "Shell", lines: [[.value(s)]])
}

func terminalRow() -> Row? {
    let env = ProcessInfo.processInfo.environment
    guard var t = env["TERM_PROGRAM"].flatMap({ $0.isEmpty ? nil : $0 }) ?? env["TERM"].flatMap({ $0.isEmpty ? nil : $0 }) else { return nil }
    if let pretty = terminalNames[t] { t = pretty }
    if let v = env["TERM_PROGRAM_VERSION"], !v.isEmpty, env["TERM_PROGRAM"] != nil { t += " \(v)" }
    return Row(label: "Terminal", lines: [[.value(t)]])
}

func packagesRow() -> Row? {
    let prefix = FileManager.default.fileExists(atPath: "/opt/homebrew") ? "/opt/homebrew" : "/usr/local"
    func count(_ dir: String) -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: "\(prefix)/\(dir)")) ?? []).filter { !$0.hasPrefix(".") }.count
    }
    var parts: [Part] = []
    for (dir, unit) in [("Cellar", "brew"), ("Caskroom", "cask")] where count(dir) > 0 {
        parts += (parts.isEmpty ? [] : [sep()]) + [.value("\(count(dir))"), .dim(" \(unit)")]
    }
    return parts.isEmpty ? nil : Row(label: "Packages", lines: [parts])
}

func themeRow(accent: RGB) -> Row {
    let d = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)
    var mode = d?["AppleInterfaceStyle"] as? String == "Dark" ? "Dark" : "Light"
    if d?["AppleInterfaceStyleSwitchesAutomatically"] as? Bool == true { mode = "Auto" }
    let name: String? = (d?["AppleAccentColor"] as? Int).map { accentNames[$0] } ?? "Multicolor"
    var parts: [Part] = [.value(mode)]
    if let name { parts += [sep(), .dot(accent), .value(" \(name) accent")] }
    return Row(label: "Theme", lines: [parts])
}

/// Runs the slow collectors (subprocesses, icon) concurrently with the native ones.
@MainActor
func collect(logo choice: String) async -> (Report, [LogoSet]) {
    async let displaysData = profiler("SPDisplaysDataType")
    async let powerData = profiler("SPPowerDataType")
    async let logo = Task.detached { loadLogos(choice, model: sysctlString("hw.model")) }.value
    async let wifi = Task.detached { wifiRow() }.value
    async let shell = Task.detached { shellRow() }.value
    async let hardwareData: Data? = productName() == nil ? profiler("SPHardwareDataType") : nil

    let accent = accentColor()
    let displays = await displaysData.map(parseDisplays)
    let power = await powerData

    var rows: [Row?] = [osRow(), hostRow(hardware: await hardwareData), chipRow(), gpuRow(metal: displays?.metal)]
    rows += memoryRows().map { Optional($0) }
    rows += [diskRow(), batteryRow(power: power), displayRow(displays?.displays ?? []), localIPRow(), await wifi, uptimeRow(), await shell,
             terminalRow(), packagesRow(), themeRow(accent: accent)]

    let user = userShortName(NSUserName())
    var host = SCDynamicStoreCopyLocalHostName(nil) as String?
    if host == nil {
        var buf = [CChar](repeating: 0, count: 256)
        if gethostname(&buf, buf.count) == 0 { host = cString(buf).replacing(/\.local$/, with: "") }
    }
    return (Report(user: user, host: host ?? "", rows: rows.compactMap { $0 }, accent: accent), await logo)
}
