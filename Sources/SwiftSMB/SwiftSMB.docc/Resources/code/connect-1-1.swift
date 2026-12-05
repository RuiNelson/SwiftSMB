// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "ShareExplorer",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/RuiNelson/SwiftSMB.git", from: "5.3.0"),
    ],
    targets: [
        .executableTarget(
            name: "ShareExplorer",
            dependencies: [
                .product(name: "SwiftSMB", package: "SwiftSMB"),
            ]
        ),
    ]
)
