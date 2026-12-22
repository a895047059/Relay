// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RelayCore",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "RelayCore",
            targets: ["RelayCore"]
        )
    ],
    targets: [
        .target(
            name: "RelayCore",
            resources: [
                .copy("Resources/themes.json"),
                .copy("Resources/locales.json")
            ]
        ),
        .testTarget(
            name: "RelayCoreTests",
            dependencies: ["RelayCore"]
        )
    ]
)
