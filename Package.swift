// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "macfetch",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MacFetchKit"),
        .executableTarget(name: "macfetch", dependencies: ["MacFetchKit"]),
        .testTarget(
            name: "MacFetchKitTests",
            dependencies: ["MacFetchKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
