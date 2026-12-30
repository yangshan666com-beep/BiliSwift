// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "BiliCore",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "BiliCore",
            targets: ["BiliCore"]
        )
    ],
    targets: [
        .target(
            name: "BiliCore",
            swiftSettings: [
                .enableUpcomingFeature("NonisolatedNonsendingByDefault")
            ]
        ),
        .testTarget(
            name: "BiliCoreTests",
            dependencies: ["BiliCore"]
        )
    ]
)
