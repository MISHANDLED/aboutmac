// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "aboutmac",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AboutMacKit"),
        .executableTarget(name: "aboutmac", dependencies: ["AboutMacKit"]),
        .testTarget(
            name: "AboutMacKitTests",
            dependencies: ["AboutMacKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
