import CoreWLAN
import Darwin
import Foundation
import SystemConfiguration

/// 4 filled glyphs at -55 or better, then 3 / 2 / 1.
public func signalBars(rssi: Int) -> Int { rssi >= -55 ? 4 : rssi >= -67 ? 3 : rssi >= -75 ? 2 : 1 }

/// Raw CWPHYMode (4 = n, 5 = ac, 6 = ax, 7 = be) and CWChannelBand (3 = 6 GHz) to a label.
public func wifiLabel(phyRaw: Int, bandRaw: Int) -> String? {
    switch phyRaw {
    case 1: return "802.11a"
    case 2: return "802.11b"
    case 3: return "802.11g"
    case 4: return "Wi‑Fi 4"
    case 5: return "Wi‑Fi 5"
    case 6: return bandRaw == 3 ? "Wi‑Fi 6E" : "Wi‑Fi 6"
    case 7: return "Wi‑Fi 7"
    default: return nil
    }
}

/// SSID from `ipconfig getsummary`; nil when absent or redacted.
public func parseSSID(_ summary: String) -> String? {
    guard let m = summary.firstMatch(of: /(?m)^\s*SSID : (.+)$/) else { return nil }
    let s = m.1.trimmingCharacters(in: .whitespaces)
    return s.isEmpty || s == "<redacted>" ? nil : s
}

func primaryInterface() -> String? {
    guard let store = SCDynamicStoreCreate(nil, "macfetch" as CFString, nil, nil),
          let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
    else { return nil }
    return global["PrimaryInterface"] as? String
}

func localIPRow() -> Row? {
    guard let name = primaryInterface() else { return nil }
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return nil }
    defer { freeifaddrs(list) }
    var p = list
    while let ifa = p?.pointee {
        defer { p = ifa.ifa_next }
        guard cString(Array(UnsafeBufferPointer(start: ifa.ifa_name, count: strlen(ifa.ifa_name) + 1))) == name,
              let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
        guard inet_ntop(AF_INET, &addr, &buf, socklen_t(buf.count)) != nil else { return nil }
        return Row(label: "Local IP", lines: [[.value(cString(buf)), sep(), .dim(name)]])
    }
    return nil
}

func ipconfigSSID(_ interface: String) -> String? {
    runCapture("/usr/sbin/ipconfig", ["getsummary", interface], timeout: 1).flatMap { parseSSID(String(decoding: $0, as: UTF8.self)) }
}

func wifiRow(_ iface: CWInterface? = CWWiFiClient.shared().interface(), ssidFallback: (String) -> String? = ipconfigSSID) -> Row? {
    guard let iface else { return nil }
    guard iface.powerOn() else { return Row(label: "Wi‑Fi", lines: [[.value("off")]]) }
    guard let channel = iface.wlanChannel() else { return Row(label: "Wi‑Fi", lines: [[.value("not connected")]]) }
    let rssi = iface.rssiValue()
    var ssid = iface.ssid()
    if ssid == nil, let name = iface.interfaceName { ssid = ssidFallback(name) }
    var parts: [Part] = [.signal(signalBars(rssi: rssi))]
    if let ssid { parts += [.value(ssid), sep()] }
    let bandRaw = channel.channelBand.rawValue
    if let label = wifiLabel(phyRaw: iface.activePHYMode().rawValue, bandRaw: bandRaw) { parts += [.value(label), sep()] }
    if let band = [1: "2.4 GHz", 2: "5 GHz", 3: "6 GHz"][bandRaw] { parts += [.value(band), sep()] }
    parts += [.value("ch \(channel.channelNumber)"), sep(), .value("\(Int(iface.transmitRate())) Mbps")]
    if rssi != 0 { parts += [sep(), .dim("−\(abs(rssi)) dBm")] }
    return Row(label: "Wi‑Fi", lines: [parts])
}
