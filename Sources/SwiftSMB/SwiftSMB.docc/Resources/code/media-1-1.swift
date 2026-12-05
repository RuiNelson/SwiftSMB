// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "PlayerApp",
    platforms: [.macOS(.v14), .iOS(.v17)],
    dependencies: [
        .package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "5.3.0"),
    ],
    targets: [
        .target(
            name: "PlayerApp",
            dependencies: [
                .product(name: "SwiftSMB", package: "SwiftSMB"),
                .product(name: "SwiftSMBAVFoundation", package: "SwiftSMB"),
            ]
        ),
    ]
)
