import Foundation

public struct Display: Equatable, Sendable {
    public var name: String
    public var width: Int, height: Int
    public var hertz: Int?
    public var builtIn: Bool
}

public struct DisplayInfo: Sendable {
    public var displays: [Display] = []
    public var metal: String?
}

/// Parses `system_profiler -json SPDisplaysDataType`. Built-in display first.
public func parseDisplays(_ data: Data) -> DisplayInfo {
    var info = DisplayInfo()
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let gpus = root["SPDisplaysDataType"] as? [[String: Any]] else { return info }
    for gpu in gpus {
        if info.metal == nil, let m = gpu["spdisplays_mtlgpufamilysupport"] as? String,
           let n = m.firstMatch(of: /metal(\d+)/)?.1 {
            info.metal = "Metal \(n)"
        }
        for d in gpu["spdisplays_ndrvs"] as? [[String: Any]] ?? [] {
            guard let name = d["_name"] as? String else { continue }
            let dims = [d["spdisplays_pixelresolution"], d["_spdisplays_pixels"]]
                .compactMap { ($0 as? String)?.firstMatch(of: /(\d+)\s*x\s*(\d+)/) }.first
            guard let dims, let w = Int(dims.1), let h = Int(dims.2) else { continue }
            let hz = (d["_spdisplays_resolution"] as? String)?.firstMatch(of: /@\s*(\d+(?:\.\d+)?)\s*Hz/)
                .flatMap { Double($0.1) }.map { Int($0.rounded()) }
            info.displays.append(Display(name: name, width: w, height: h, hertz: hz,
                                         builtIn: d["spdisplays_connection_type"] as? String == "spdisplays_internal"))
        }
    }
    info.displays.sort { $0.builtIn && !$1.builtIn }
    return info
}
