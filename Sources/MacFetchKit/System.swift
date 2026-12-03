import Darwin
import Foundation
import IOKit
import IOKit.ps

func cString(_ buf: [CChar]) -> String {
    String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
    var buf = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
    return cString(buf)
}

func sysctlInt(_ name: String) -> Int? {
    var v: UInt64 = 0
    var size = MemoryLayout<UInt64>.size
    return sysctlbyname(name, &v, &size, nil, 0) == 0 ? Int(v) : nil
}

func sysctlStruct<T: BitwiseCopyable>(_ name: String, _ initial: T) -> T? {
    var v = initial
    var size = MemoryLayout<T>.size
    return sysctlbyname(name, &v, &size, nil, 0) == 0 ? v : nil
}

/// Runs a tool with a hard timeout. Returns stdout, or nil on failure or timeout.
func runCapture(_ path: String, _ args: [String], timeout: TimeInterval) -> Data? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 ? data : nil
}

func profiler(_ type: String) async -> Data? {
    await Task.detached { runCapture("/usr/sbin/system_profiler", ["-json", type], timeout: 3) }.value
}

// MARK: IORegistry

func registryProperty(_ entry: io_registry_entry_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

func productName() -> String? {
    let e = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
    guard e != 0 else { return nil }
    defer { IOObjectRelease(e) }
    guard let d = registryProperty(e, "product-name") as? Data else { return nil }
    let s = String(decoding: d.prefix { $0 != 0 }, as: UTF8.self)
    return s.isEmpty ? nil : s
}

func gpuCores() -> Int? {
    let e = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
    guard e != 0 else { return nil }
    defer { IOObjectRelease(e) }
    return (registryProperty(e, "gpu-core-count") as? NSNumber)?.intValue
}

// MARK: Memory, disk, battery

func memoryUsage() -> (used: Double, total: Double)? {
    guard let total = sysctlInt("hw.memsize") else { return nil }
    var s = vm_statistics64_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let n = Int(count)
    let kr = withUnsafeMutablePointer(to: &s) {
        $0.withMemoryRebound(to: integer_t.self, capacity: n) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
    }
    guard kr == KERN_SUCCESS else { return nil }
    let pages = Double(s.internal_page_count) - Double(s.purgeable_count) + Double(s.wire_count) + Double(s.compressor_page_count)
    return (pages * Double(getpagesize()), Double(total))
}

func swapUsage() -> (used: Double, total: Double)? {
    guard let x = sysctlStruct("vm.swapusage", xsw_usage()), x.xsu_used > 0 else { return nil }
    return (Double(x.xsu_used), Double(x.xsu_total))
}

func diskUsage() -> (used: Double, total: Double, name: String?)? {
    let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeNameKey]
    guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
          let total = v.volumeTotalCapacity, let avail = v.volumeAvailableCapacityForImportantUsage, total > 0
    else { return nil }
    return (Double(Int64(total) - avail), Double(total), v.volumeName)
}

func powerSource() -> (percent: Int, charging: Bool, onAC: Bool)? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
    for ps in list {
        guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
              d["Type"] as? String == "InternalBattery",
              let cur = d["Current Capacity"] as? Int, let max = d["Max Capacity"] as? Int, max > 0 else { continue }
        return (Int((Double(cur) / Double(max) * 100).rounded()), d["Is Charging"] as? Bool ?? false,
                d["Power Source State"] as? String == "AC Power")
    }
    return nil
}

/// Cycle count and health from `system_profiler -json SPPowerDataType`.
func parseBatteryHealth(_ data: Data) -> (cycles: Int?, health: String?) {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let items = root["SPPowerDataType"] as? [[String: Any]] else { return (cycles: nil, health: nil) }
    for item in items {
        if let h = item["sppower_battery_health_info"] as? [String: Any] {
            return (h["sppower_battery_cycle_count"] as? Int, h["sppower_battery_health_maximum_capacity"] as? String)
        }
    }
    return (cycles: nil, health: nil)
}
