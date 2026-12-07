// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TrendsKit",
    platforms: [.macOS("27.0"), .iOS("27.0"), .watchOS("27.0")],
    products: [
        .library(name: "TrendsKit", targets: ["TrendsKit"]),
        .executable(name: "trendcloud-cli", targets: ["trendcloud-cli"]),
    ],
    targets: [
        .target(name: "TrendsKit"),
        .executableTarget(name: "trendcloud-cli", dependencies: ["TrendsKit"]),
        .testTarget(name: "TrendsKitTests", dependencies: ["TrendsKit"], resources: [.copy("Fixtures")]),
    ]
)
